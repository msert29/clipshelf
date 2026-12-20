import Foundation
import LinkPresentation
import AppKit

public struct FetchedLinkPreview: Sendable {
    public let title: String?
    public let domain: String
    public let thumbnailPath: String?
    public let faviconPath: String?
}

public enum LinkPreviewService {
    /// Uses Apple's LinkPresentation framework to fetch page title, og-image thumbnail, and favicon.
    public static func fetchPreview(for urlString: String, blobStore: BlobStore) async -> FetchedLinkPreview? {
        guard let url = URL(string: urlString) else { return nil }
        let domain = url.host?.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression) ?? urlString

        let metadata: LPLinkMetadata? = await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                let provider = LPMetadataProvider()
                provider.timeout = 8.0
                provider.startFetchingMetadata(for: url) { meta, _ in
                    continuation.resume(returning: meta)
                }
            }
        }

        guard let metadata else {
            return FetchedLinkPreview(title: nil, domain: domain, thumbnailPath: nil, faviconPath: nil)
        }

        var thumbPath: String?
        if let imageProvider = metadata.imageProvider {
            if let data = await loadImageData(from: imageProvider) {
                if let thumb = ImageProcessor.generateThumbnailData(from: data, maxPixelSize: 512) {
                    thumbPath = try? blobStore.saveBlob(thumb.data, fileExtension: thumb.ext)
                }
            }
        }

        var iconPath: String?
        if let iconProvider = metadata.iconProvider {
            if let data = await loadImageData(from: iconProvider) {
                if let thumb = ImageProcessor.generateThumbnailData(from: data, maxPixelSize: 128) {
                    iconPath = try? blobStore.saveBlob(thumb.data, fileExtension: thumb.ext)
                }
            }
        }

        return FetchedLinkPreview(
            title: metadata.title,
            domain: domain,
            thumbnailPath: thumbPath,
            faviconPath: iconPath
        )
    }

    private static func loadImageData(from provider: NSItemProvider) async -> Data? {
        await withCheckedContinuation { continuation in
            if provider.canLoadObject(ofClass: NSImage.self) {
                provider.loadObject(ofClass: NSImage.self) { object, _ in
                    if let image = object as? NSImage,
                       let tiff = image.tiffRepresentation {
                        continuation.resume(returning: tiff)
                    } else {
                        continuation.resume(returning: nil)
                    }
                }
            } else {
                continuation.resume(returning: nil)
            }
        }
    }
}
