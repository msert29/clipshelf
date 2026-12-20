import Foundation
import AppKit
import ImageIO
import ClipshelfCore

/// Off-main-thread thumbnail cache & loader so strip and grid scrolling never decode full images on the main thread.
public final class ThumbnailLoader {
    public static let shared = ThumbnailLoader()

    private let cache = NSCache<NSString, NSImage>()
    private let decodeQueue = DispatchQueue(label: "com.clipshelf.thumbnails", qos: .userInteractive, attributes: .concurrent)

    private init() {
        cache.countLimit = 400
        cache.totalCostLimit = 64 * 1024 * 1024 // 64 MB ceiling for cached thumbnails
    }

    public func cachedImage(for key: String) -> NSImage? {
        cache.object(forKey: key as NSString)
    }

    public func loadThumbnail(
        relativePath: String,
        blobStore: BlobStore,
        maxPixelSize: Int = 512,
        completion: @escaping (NSImage?) -> Void
    ) {
        let cacheKey = "\(relativePath)#\(maxPixelSize)"
        if let cached = cache.object(forKey: cacheKey as NSString) {
            completion(cached)
            return
        }

        let fileURL = blobStore.url(for: relativePath)
        decodeQueue.async { [weak self] in
            guard let self else { return }
            guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true
            ]
            let cgImg = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(source, 0, nil)

            guard let cgImg else {
                DispatchQueue.main.async { completion(nil) }
                return
            }

            let nsImage = NSImage(cgImage: cgImg, size: NSSize(width: cgImg.width, height: cgImg.height))
            let cost = cgImg.width * cgImg.height * 4
            self.cache.setObject(nsImage, forKey: cacheKey as NSString, cost: cost)
            DispatchQueue.main.async {
                completion(nsImage)
            }
        }
    }

    public func clearCache() {
        cache.removeAllObjects()
    }
}
