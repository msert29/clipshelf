import Foundation
import CoreServices

public protocol ScreenshotWatcherDelegate: AnyObject {
    func screenshotWatcher(_ watcher: ScreenshotWatcher, didImportScreenshot clip: Clip)
    func screenshotWatcher(_ watcher: ScreenshotWatcher, didUpdateEnrichedScreenshot clip: Clip)
}

public final class ScreenshotWatcher: @unchecked Sendable {
    public weak var delegate: ScreenshotWatcherDelegate?

    private let database: ClipDatabase
    private let settings: AppSettingsStore
    private let watchQueue = DispatchQueue(label: "com.clipshelf.screenshots", qos: .utility)
    private var streamRef: FSEventStreamRef?
    private var watchedURL: URL?
    private var seenFiles: Set<String> = []
    private let screenshotExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "pdf"]

    public init(database: ClipDatabase, settings: AppSettingsStore) {
        self.database = database
        self.settings = settings
    }

    deinit {
        stop()
    }

    public func start() {
        guard settings.screenshotWatchEnabled else { return }
        let folder = settings.resolvedScreenshotFolder()
        startWatching(folder: folder)
    }

    public func restart() {
        stop()
        start()
    }

    public func stop() {
        watchQueue.sync {
            if let stream = streamRef {
                FSEventStreamStop(stream)
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
                streamRef = nil
            }
            watchedURL = nil
        }
    }

    private func startWatching(folder: URL) {
        watchQueue.async { [weak self] in
            guard let self else { return }
            if self.streamRef != nil {
                FSEventStreamStop(self.streamRef!)
                FSEventStreamInvalidate(self.streamRef!)
                FSEventStreamRelease(self.streamRef!)
                self.streamRef = nil
            }
            self.watchedURL = folder
            self.seedExistingFiles(in: folder)

            var context = FSEventStreamContext(
                version: 0,
                info: Unmanaged.passUnretained(self).toOpaque(),
                retain: nil,
                release: nil,
                copyDescription: nil
            )

            let paths = [folder.path] as CFArray
            let flags = FSEventStreamCreateFlags(
                kFSEventStreamCreateFlagUseCFTypes |
                kFSEventStreamCreateFlagFileEvents |
                kFSEventStreamCreateFlagNoDefer
            )

            let callback: FSEventStreamCallback = { _, clientInfo, numEvents, eventPaths, eventFlags, _ in
                guard let clientInfo else { return }
                let watcher = Unmanaged<ScreenshotWatcher>.fromOpaque(clientInfo).takeUnretainedValue()
                let paths = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String] ?? []
                for idx in 0..<numEvents {
                    guard idx < paths.count else { continue }
                    let path = paths[idx]
                    let flag = eventFlags[idx]
                    let isCreatedOrRenamed = (flag & UInt32(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemModified)) != 0
                    let isFile = (flag & UInt32(kFSEventStreamEventFlagItemIsFile)) != 0
                    if isCreatedOrRenamed && isFile {
                        watcher.handleCandidatePath(path)
                    }
                }
            }

            if let stream = FSEventStreamCreate(
                kCFAllocatorDefault,
                callback,
                &context,
                paths,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                0.35, // Low latency so screenshots appear within 2 s
                flags
            ) {
                FSEventStreamSetDispatchQueue(stream, self.watchQueue)
                FSEventStreamStart(stream)
                self.streamRef = stream
            }
        }
    }

    private func seedExistingFiles(in folder: URL) {
        seenFiles.removeAll()
        if let items = try? FileManager.default.contentsOfDirectory(atPath: folder.path) {
            for item in items {
                seenFiles.insert(folder.appendingPathComponent(item).path)
            }
        }
    }

    private func handleCandidatePath(_ path: String) {
        guard settings.screenshotWatchEnabled else { return }
        guard !settings.rules.isPaused() else { return }
        guard !settings.rules.disabledKinds.contains(.screenshot) else { return }
        guard !seenFiles.contains(path) else { return }

        let url = URL(fileURLWithPath: path)
        // Ignore hidden temp files created by screencaptureui before atomic rename (e.g. ".Screenshot ...")
        guard !url.lastPathComponent.hasPrefix(".") else { return }
        guard screenshotExtensions.contains(url.pathExtension.lowercased()) else { return }
        guard FileManager.default.fileExists(atPath: path) else { return }

        // Check if this is actually a screenshot (xattr or standard macOS name)
        guard isLikelyScreenshot(url: url) else { return }
        seenFiles.insert(path)

        // Small settle delay to ensure the file write is flushed
        watchQueue.asyncAfter(deadline: .now() + .milliseconds(250)) { [weak self] in
            self?.importScreenshot(at: url)
        }
    }

    private func isLikelyScreenshot(url: URL) -> Bool {
        // Check macOS extended attribute kMDItemIsScreenCapture
        let attrName = "com.apple.metadata:kMDItemIsScreenCapture"
        let size = getxattr(url.path, attrName, nil, 0, 0, 0)
        if size > 0 {
            return true
        }
        // Fallback name check (localized or standard English macOS screenshot prefix)
        let lower = url.lastPathComponent.lowercased()
        return lower.hasPrefix("screenshot ") ||
            lower.hasPrefix("screen shot ") ||
            lower.hasPrefix("cleanShot") ||
            lower.contains("screenshot")
    }

    private func importScreenshot(at fileURL: URL) {
        guard let fileData = try? Data(contentsOf: fileURL), !fileData.isEmpty else { return }

        if let limitMB = settings.rules.sizeLimitMB, Int64(fileData.count) > Int64(limitMB) * 1024 * 1024 {
            return
        }

        let clipID = UUID()
        guard let (blobPath, byteSize) = try? database.blobStore.copyFileIntoBlobs(from: fileURL, id: clipID) else {
            return
        }

        let blobURL = database.blobStore.url(for: blobPath)
        let pixelSize = ImageProcessor.pixelSize(at: blobURL)
        var thumbPath: String?
        if let thumb = ImageProcessor.generateThumbnailData(from: blobURL, maxPixelSize: 512) {
            thumbPath = try? database.blobStore.saveBlob(thumb.data, fileExtension: thumb.ext)
        }

        let hash = BlobStore.sha256Hex(fileData)
        let now = Date()
        let clip = Clip(
            id: clipID,
            kind: .screenshot,
            createdAt: now,
            lastCopiedAt: now,
            sourceBundleID: "com.apple.screencaptureui",
            sourceAppName: "Screenshot",
            title: fileURL.lastPathComponent,
            blobPath: blobPath,
            thumbnailPath: thumbPath,
            pixelSize: pixelSize,
            byteSize: byteSize,
            contentHash: hash
        )

        guard let result = try? database.insertOrDedupe(clip) else { return }
        let savedClip = result.clip

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.delegate?.screenshotWatcher(self, didImportScreenshot: savedClip)
        }

        // Run Vision OCR so screenshot text is searchable within seconds
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            if let ocr = await VisionOCRService.recognizeText(at: blobURL) {
                try? self.database.updateOCRText(clipID: savedClip.id, ocrText: ocr)
                if let updated = try? self.database.fetchClip(id: savedClip.id) {
                    DispatchQueue.main.async {
                        self.delegate?.screenshotWatcher(self, didUpdateEnrichedScreenshot: updated)
                    }
                }
            }
        }
    }
}
