import Foundation
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Vision
import CoreImage
import QuickLookThumbnailing

public enum ImageExportFormat: String, CaseIterable, Sendable {
    case png
    case jpeg
    case heic
    case webp

    public var displayName: String {
        switch self {
        case .png: return "PNG"
        case .jpeg: return "JPEG"
        case .heic: return "HEIC"
        case .webp: return "WebP"
        }
    }

    public var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        case .heic: return "heic"
        case .webp: return "webp"
        }
    }

    public var utType: UTType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        case .heic: return .heic
        case .webp: return .webP
        }
    }
}

public enum ImageProcessorError: Error, LocalizedError {
    case unreadableImage
    case encodingFailed
    case backgroundRemovalUnavailable
    case backgroundRemovalFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unreadableImage: return "Could not decode image data."
        case .encodingFailed: return "Could not encode image in requested format."
        case .backgroundRemovalUnavailable: return "Foreground mask segmentation requires macOS 14 or newer."
        case .backgroundRemovalFailed(let msg): return "Background removal failed: \(msg)"
        }
    }
}

public enum ImageProcessor {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    /// Returns pixel dimensions without decoding the full bitmap into memory.
    public static func pixelSize(of data: Data) -> PixelSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else {
            return nil
        }
        return PixelSize(width: w, height: h)
    }

    public static func pixelSize(at url: URL) -> PixelSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else {
            return nil
        }
        return PixelSize(width: w, height: h)
    }

    /// Creates a thumbnail (max 512 px, HEIC preferred with JPEG fallback) off the main thread.
    public static func generateThumbnailData(from imageData: Data, maxPixelSize: Int = 512) -> (data: Data, ext: String)? {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil) else { return nil }
        return generateThumbnailData(from: source, maxPixelSize: maxPixelSize)
    }

    public static func generateThumbnailData(from fileURL: URL, maxPixelSize: Int = 512) -> (data: Data, ext: String)? {
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil) else { return nil }
        return generateThumbnailData(from: source, maxPixelSize: maxPixelSize)
    }

    private static func generateThumbnailData(from source: CGImageSource, maxPixelSize: Int) -> (data: Data, ext: String)? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgThumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        if let heic = encode(cgImage: cgThumb, format: .heic, quality: 0.82) {
            return (heic, "heic")
        }
        if let jpeg = encode(cgImage: cgThumb, format: .jpeg, quality: 0.82) {
            return (jpeg, "jpg")
        }
        return nil
    }

    /// Generates a QuickLook thumbnail for arbitrary files / videos / PDFs off the main thread.
    public static func generateQuickLookThumbnail(for fileURL: URL, maxPixelSize: Int = 512) async -> (data: Data, ext: String)? {
        let size = CGSize(width: maxPixelSize, height: maxPixelSize)
        let request = QLThumbnailGenerator.Request(
            fileAt: fileURL,
            size: size,
            scale: 2.0,
            representationTypes: .thumbnail
        )
        do {
            let rep = try await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
            let cgImage = rep.cgImage
            if let png = encode(cgImage: cgImage, format: .png) {
                return (png, "png")
            }
            return nil
        } catch {
            return nil
        }
    }

    public static func encode(cgImage: CGImage, format: ImageExportFormat, quality: CGFloat = 0.9) -> Data? {
        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            mutableData,
            format.utType.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        var properties: [CFString: Any] = [:]
        if format == .jpeg || format == .heic || format == .webp {
            properties[kCGImageDestinationLossyCompressionQuality] = quality
        }
        CGImageDestinationAddImage(dest, cgImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return mutableData as Data
    }

    public static func convert(imageURL: URL, to format: ImageExportFormat, quality: CGFloat = 0.92) throws -> (data: Data, pixelSize: PixelSize) {
        guard let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ImageProcessorError.unreadableImage
        }
        guard let data = encode(cgImage: cgImage, format: format, quality: quality) else {
            throw ImageProcessorError.encodingFailed
        }
        return (data, PixelSize(width: cgImage.width, height: cgImage.height))
    }

    public static func resize(
        imageURL: URL,
        targetWidth: Int,
        targetHeight: Int,
        format: ImageExportFormat = .png
    ) throws -> (data: Data, pixelSize: PixelSize) {
        guard targetWidth > 0, targetHeight > 0,
              let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ImageProcessorError.unreadableImage
        }

        let colorSpace = cgImage.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let ctx = CGContext(
            data: nil,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            throw ImageProcessorError.encodingFailed
        }
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        guard let resized = ctx.makeImage(),
              let data = encode(cgImage: resized, format: format) else {
            throw ImageProcessorError.encodingFailed
        }
        return (data, PixelSize(width: targetWidth, height: targetHeight))
    }

    public static func resizeByScale(imageURL: URL, scale: Double, format: ImageExportFormat = .png) throws -> (data: Data, pixelSize: PixelSize) {
        guard let size = pixelSize(at: imageURL) else {
            throw ImageProcessorError.unreadableImage
        }
        let w = max(1, Int(round(Double(size.width) * scale)))
        let h = max(1, Int(round(Double(size.height) * scale)))
        return try resize(imageURL: imageURL, targetWidth: w, targetHeight: h, format: format)
    }

    /// Removes image background using Vision's VNGenerateForegroundInstanceMaskRequest (macOS 14+).
    public static func removeBackground(imageURL: URL) throws -> (data: Data, pixelSize: PixelSize) {
        guard let ciImage = CIImage(contentsOf: imageURL) else {
            throw ImageProcessorError.unreadableImage
        }
        let handler = VNImageRequestHandler(ciImage: ciImage, options: [:])
        let request = VNGenerateForegroundInstanceMaskRequest()
        do {
            try handler.perform([request])
            guard let observation = request.results?.first else {
                throw ImageProcessorError.backgroundRemovalFailed("No foreground subject detected.")
            }
            let maskBuffer = try observation.generateScaledMaskForImage(
                forInstances: observation.allInstances,
                from: handler
            )
            let maskImage = CIImage(cvPixelBuffer: maskBuffer)
            guard let blendFilter = CIFilter(name: "CIBlendWithMask") else {
                throw ImageProcessorError.backgroundRemovalFailed("Missing CIBlendWithMask filter.")
            }
            let clearBG = CIImage(color: CIColor.clear).cropped(to: ciImage.extent)
            blendFilter.setValue(ciImage, forKey: kCIInputImageKey)
            blendFilter.setValue(clearBG, forKey: kCIInputBackgroundImageKey)
            blendFilter.setValue(maskImage, forKey: kCIInputMaskImageKey)

            guard let output = blendFilter.outputImage,
                  let cgResult = ciContext.createCGImage(output, from: ciImage.extent),
                  let pngData = encode(cgImage: cgResult, format: .png) else {
                throw ImageProcessorError.encodingFailed
            }
            return (pngData, PixelSize(width: cgResult.width, height: cgResult.height))
        } catch let error as ImageProcessorError {
            throw error
        } catch {
            throw ImageProcessorError.backgroundRemovalFailed(error.localizedDescription)
        }
    }

    /// Converts SVG markup to PNG bytes using NSImage / CoreGraphics when exporting SVG as PNG.
    public static func rasterizeSVG(_ svgMarkup: String, size: CGSize = CGSize(width: 512, height: 512)) -> Data? {
        guard let data = svgMarkup.data(using: .utf8),
              let image = NSImage(data: data) else {
            return nil
        }
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width),
            pixelsHigh: Int(size.height),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
        guard let rep else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: CGRect(origin: .zero, size: size), from: .zero, operation: .sourceOver, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
