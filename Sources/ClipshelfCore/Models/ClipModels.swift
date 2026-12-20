import Foundation
import CoreGraphics

// MARK: - ClipKind

public enum ClipKind: String, Codable, CaseIterable, Hashable, Sendable {
    case text
    case richText
    case link
    case code
    case color
    case svg
    case image
    case screenshot
    case file
    case video
    case audio
    case multi

    public var displayName: String {
        switch self {
        case .text: return "Text"
        case .richText: return "Rich text"
        case .link: return "Link"
        case .code: return "Code"
        case .color: return "Color"
        case .svg: return "SVG"
        case .image: return "Image"
        case .screenshot: return "Screenshot"
        case .file: return "File"
        case .video: return "Video"
        case .audio: return "Audio"
        case .multi: return "Multi"
        }
    }

    public var detailChipName: String {
        switch self {
        case .svg: return "Asset"
        default: return displayName
        }
    }

    public var symbolName: String {
        switch self {
        case .text: return "doc.plaintext"
        case .richText: return "doc.richtext"
        case .link: return "link"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .color: return "paintpalette"
        case .svg: return "square.on.circle"
        case .image: return "photo"
        case .screenshot: return "camera.viewfinder"
        case .file: return "doc"
        case .video: return "play.rectangle"
        case .audio: return "waveform"
        case .multi: return "square.stack.3d.up"
        }
    }

    public var isImageLike: Bool {
        self == .image || self == .screenshot
    }
}

// MARK: - CollectionTint

public enum CollectionTint: String, Codable, CaseIterable, Hashable, Sendable {
    case blue
    case red
    case green
    case brown
    case purple
    case orange
    case teal
    case pink

    public var displayName: String {
        rawValue.capitalized
    }

    /// RGB components tuned to ~35% saturation on dark surfaces so white labels remain high-contrast.
    public var rgbComponents: (r: Double, g: Double, b: Double) {
        switch self {
        case .blue:   return (0.22, 0.35, 0.56)
        case .red:    return (0.56, 0.24, 0.25)
        case .green:  return (0.23, 0.48, 0.30)
        case .brown:  return (0.48, 0.35, 0.25)
        case .purple: return (0.42, 0.28, 0.56)
        case .orange: return (0.58, 0.36, 0.20)
        case .teal:   return (0.20, 0.45, 0.48)
        case .pink:   return (0.56, 0.26, 0.42)
        }
    }
}

// MARK: - Collection

public struct ClipCollection: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var colorTint: CollectionTint
    public var sortIndex: Int
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        colorTint: CollectionTint = .blue,
        sortIndex: Int = 0,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.colorTint = colorTint
        self.sortIndex = sortIndex
        self.createdAt = createdAt
    }
}

// MARK: - Reminder

public enum ClipReminder: Codable, Hashable, Sendable {
    case date(Date)
    case onReturnToSourceApp(bundleID: String, appName: String)

    public var descriptionText: String {
        switch self {
        case .date(let date):
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            return formatter.string(from: date)
        case .onReturnToSourceApp(_, let appName):
            return "When returning to \(appName)"
        }
    }
}

// MARK: - LinkMetadata

public struct ClipLinkMeta: Codable, Hashable, Sendable {
    public var title: String?
    public var domain: String?
    public var faviconPath: String?
    public var summary: String?

    public init(title: String? = nil, domain: String? = nil, faviconPath: String? = nil, summary: String? = nil) {
        self.title = title
        self.domain = domain
        self.faviconPath = faviconPath
        self.summary = summary
    }
}

// MARK: - PixelSize

public struct PixelSize: Codable, Hashable, Sendable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    public var formatted: String {
        "\(width) × \(height)"
    }
}

// MARK: - Clip

public struct Clip: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var kind: ClipKind
    public var createdAt: Date
    public var lastCopiedAt: Date
    public var lastOpenedAt: Date?
    public var sourceBundleID: String
    public var sourceAppName: String
    public var title: String
    public var plainText: String?
    public var rtfData: Data?
    public var url: String?
    public var colorHex: String?
    public var svgMarkup: String?
    public var blobPath: String?
    public var thumbnailPath: String?
    public var pixelSize: PixelSize?
    public var byteSize: Int64
    public var ocrText: String?
    public var linkMeta: ClipLinkMeta?
    public var isFavorite: Bool
    public var isPinned: Bool
    public var keyboardSlot: Int? // 0...9 custom slot
    public var inlineTrigger: String? // e.g. ";welcome"
    public var reminder: ClipReminder?
    public var collectionIDs: [UUID]
    public var childIDs: [UUID]
    public var contentHash: String

    public init(
        id: UUID = UUID(),
        kind: ClipKind,
        createdAt: Date = Date(),
        lastCopiedAt: Date = Date(),
        lastOpenedAt: Date? = nil,
        sourceBundleID: String = "",
        sourceAppName: String = "Unknown",
        title: String,
        plainText: String? = nil,
        rtfData: Data? = nil,
        url: String? = nil,
        colorHex: String? = nil,
        svgMarkup: String? = nil,
        blobPath: String? = nil,
        thumbnailPath: String? = nil,
        pixelSize: PixelSize? = nil,
        byteSize: Int64 = 0,
        ocrText: String? = nil,
        linkMeta: ClipLinkMeta? = nil,
        isFavorite: Bool = false,
        isPinned: Bool = false,
        keyboardSlot: Int? = nil,
        inlineTrigger: String? = nil,
        reminder: ClipReminder? = nil,
        collectionIDs: [UUID] = [],
        childIDs: [UUID] = [],
        contentHash: String
    ) {
        self.id = id
        self.kind = kind
        self.createdAt = createdAt
        self.lastCopiedAt = lastCopiedAt
        self.lastOpenedAt = lastOpenedAt
        self.sourceBundleID = sourceBundleID
        self.sourceAppName = sourceAppName
        self.title = title
        self.plainText = plainText
        self.rtfData = rtfData
        self.url = url
        self.colorHex = colorHex
        self.svgMarkup = svgMarkup
        self.blobPath = blobPath
        self.thumbnailPath = thumbnailPath
        self.pixelSize = pixelSize
        self.byteSize = byteSize
        self.ocrText = ocrText
        self.linkMeta = linkMeta
        self.isFavorite = isFavorite
        self.isPinned = isPinned
        self.keyboardSlot = keyboardSlot
        self.inlineTrigger = inlineTrigger
        self.reminder = reminder
        self.collectionIDs = collectionIDs
        self.childIDs = childIDs
        self.contentHash = contentHash
    }

    /// True if retention auto-purge must skip this clip.
    public var isProtectedFromPurge: Bool {
        isFavorite || isPinned || !collectionIDs.isEmpty || keyboardSlot != nil || inlineTrigger != nil || reminder != nil
    }

    public var formattedByteSize: String {
        if byteSize < 1024 {
            return "\(byteSize) bytes"
        }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: byteSize)
    }

    public var characterCount: Int {
        plainText?.count ?? 0
    }

    public var wordCount: Int {
        guard let text = plainText else { return 0 }
        return text.split { $0.isWhitespace || $0.isNewline }.count
    }

    public func relativeTimeString(relativeTo now: Date = Date()) -> String {
        let interval = max(0, now.timeIntervalSince(lastCopiedAt))
        if interval < 45 {
            return "Just now"
        } else if interval < 3600 {
            let mins = Int(interval / 60)
            return "\(mins) min ago"
        } else if interval < 86400 {
            let hrs = Int(interval / 3600)
            return "\(hrs) hr ago"
        } else if interval < 86400 * 7 {
            let days = Int(interval / 86400)
            return days == 1 ? "Yesterday" : "\(days)d ago"
        } else {
            let fmt = DateFormatter()
            fmt.dateFormat = "MMM d"
            return fmt.string(from: lastCopiedAt)
        }
    }
}

// MARK: - Skip Reason

public enum SkipReason: Equatable, Sendable {
    case capturePaused
    case manualCaptureMode
    case ignoredApp(appName: String)
    case concealedOrTransient
    case disabledKind(ClipKind)
    case exceedsSizeLimit(limitMB: Int)
    case sensitiveContent(category: String)

    public var userMessage: String {
        switch self {
        case .capturePaused:
            return "Skipped: capture is paused"
        case .manualCaptureMode:
            return "Skipped: manual capture mode"
        case .ignoredApp(let appName):
            return "Skipped: \(appName) is ignored"
        case .concealedOrTransient:
            return "Skipped: private pasteboard item"
        case .disabledKind(let kind):
            return "Skipped: \(kind.displayName) capture disabled"
        case .exceedsSizeLimit(let limitMB):
            return "Skipped: larger than \(limitMB) MB limit"
        case .sensitiveContent(let category):
            return "Skipped: \(category) detected"
        }
    }
}
