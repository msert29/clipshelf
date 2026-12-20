import Foundation
import CryptoKit

public final class BlobStore: @unchecked Sendable {
    public let baseDirectory: URL
    public let blobsDirectory: URL

    public static var defaultBaseDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("Clipshelf", isDirectory: true)
    }

    public init(baseDirectory: URL = BlobStore.defaultBaseDirectory) throws {
        self.baseDirectory = baseDirectory
        self.blobsDirectory = baseDirectory.appendingPathComponent("Blobs", isDirectory: true)
        try FileManager.default.createDirectory(at: blobsDirectory, withIntermediateDirectories: true)
    }

    /// Saves raw bytes into `Blobs/<uuid>[.ext]` and returns the relative filename stored in DB.
    public func saveBlob(_ data: Data, fileExtension: String? = nil, id: UUID = UUID()) throws -> String {
        let name: String
        if let ext = fileExtension, !ext.isEmpty {
            let cleanExt = ext.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            name = "\(id.uuidString).\(cleanExt)"
        } else {
            name = id.uuidString
        }
        let target = blobsDirectory.appendingPathComponent(name)
        try data.write(to: target, options: .atomic)
        return name
    }

    /// Copies a file from disk into `Blobs/<uuid>.<ext>` and returns `(relativePath, byteSize)`.
    public func copyFileIntoBlobs(from sourceURL: URL, id: UUID = UUID()) throws -> (String, Int64) {
        let ext = sourceURL.pathExtension
        let name = ext.isEmpty ? id.uuidString : "\(id.uuidString).\(ext)"
        let target = blobsDirectory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.removeItem(at: target)
        }
        try FileManager.default.copyItem(at: sourceURL, to: target)
        let attrs = try FileManager.default.attributesOfItem(atPath: target.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        return (name, size)
    }

    public func url(for relativePath: String) -> URL {
        if relativePath.hasPrefix("/") {
            return URL(fileURLWithPath: relativePath)
        }
        return blobsDirectory.appendingPathComponent(relativePath)
    }

    public func deleteBlob(at relativePath: String?) {
        guard let relativePath, !relativePath.isEmpty else { return }
        let fileURL = url(for: relativePath)
        try? FileManager.default.removeItem(at: fileURL)
    }

    public func totalDiskUsageBytes() -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: baseDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true,
                  let size = values.fileSize else { continue }
            total += Int64(size)
        }
        return total
    }

    public static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func sha256Hex(_ string: String) -> String {
        sha256Hex(Data(string.utf8))
    }
}
