import Foundation
import AppKit
import CoreGraphics

public enum CopyFormat: Sendable {
    case defaultFormat
    case plainText
    case richText
    case ocrText
    case colorHex
    case colorRGB
    case colorHSL
    case colorCMYK
    case svgMarkup
    case svgAsPNG
}

public struct PasteboardSnapshot {
    fileprivate let items: [[NSPasteboard.PasteboardType: Data]]
}

public final class PasteEngine {
    private let database: ClipDatabase
    private let settings: AppSettingsStore
    private weak var monitor: PasteboardMonitor?

    public init(database: ClipDatabase, settings: AppSettingsStore, monitor: PasteboardMonitor? = nil) {
        self.database = database
        self.settings = settings
        self.monitor = monitor
    }

    public func attachMonitor(_ monitor: PasteboardMonitor) {
        self.monitor = monitor
    }

    /// Writes clip content to NSPasteboard without triggering a synthetic ⌘V.
    public func copyToPasteboard(
        clip: Clip,
        format: CopyFormat = .defaultFormat,
        overrideText: String? = nil
    ) {
        let pb = NSPasteboard.general
        pb.clearContents()
        // Mark as internal so PasteboardMonitor won't re-capture our own copy
        pb.setData(Data([1]), forType: PasteboardConstants.internalPasteMarker)

        if let overrideText {
            pb.setString(overrideText, forType: .string)
            monitor?.syncChangeCount()
            return
        }

        switch format {
        case .plainText:
            let text = clip.plainText ?? clip.url ?? clip.colorHex ?? clip.svgMarkup ?? clip.title
            pb.setString(text, forType: .string)

        case .richText:
            if let rtf = clip.rtfData {
                pb.setData(rtf, forType: .rtf)
            }
            if let plain = clip.plainText {
                pb.setString(plain, forType: .string)
            }

        case .ocrText:
            if let ocr = clip.ocrText {
                pb.setString(ocr, forType: .string)
            }

        case .colorHex:
            let parsed = clip.colorHex.flatMap(ColorParser.parse)
            pb.setString(parsed?.hexString ?? clip.colorHex ?? clip.title, forType: .string)

        case .colorRGB:
            let parsed = clip.colorHex.flatMap(ColorParser.parse)
            pb.setString(parsed?.rgbString ?? clip.colorHex ?? clip.title, forType: .string)

        case .colorHSL:
            let parsed = clip.colorHex.flatMap(ColorParser.parse)
            pb.setString(parsed?.hslString ?? clip.colorHex ?? clip.title, forType: .string)

        case .colorCMYK:
            let parsed = clip.colorHex.flatMap(ColorParser.parse)
            pb.setString(parsed?.cmykString ?? clip.colorHex ?? clip.title, forType: .string)

        case .svgMarkup:
            pb.setString(clip.svgMarkup ?? clip.plainText ?? "", forType: .string)

        case .svgAsPNG:
            if let markup = clip.svgMarkup, let png = ImageProcessor.rasterizeSVG(markup) {
                pb.setData(png, forType: .png)
            } else if let markup = clip.svgMarkup {
                pb.setString(markup, forType: .string)
            }

        case .defaultFormat:
            writeDefaultPayload(for: clip, to: pb)
        }

        monitor?.syncChangeCount()
    }

    private func writeDefaultPayload(for clip: Clip, to pb: NSPasteboard) {
        switch clip.kind {
        case .image, .screenshot:
            if let blobPath = clip.blobPath {
                let url = database.blobStore.url(for: blobPath)
                if let data = try? Data(contentsOf: url) {
                    if url.pathExtension.lowercased() == "png" {
                        pb.setData(data, forType: .png)
                    } else if let img = NSImage(data: data), let tiff = img.tiffRepresentation {
                        pb.setData(tiff, forType: .tiff)
                    }
                    pb.writeObjects([url as NSURL])
                }
            }

        case .file, .video, .audio:
            if let blobPath = clip.blobPath {
                let url = database.blobStore.url(for: blobPath)
                pb.writeObjects([url as NSURL])
            } else if let text = clip.plainText {
                pb.setString(text, forType: .string)
            }

        case .richText:
            if let rtf = clip.rtfData {
                pb.setData(rtf, forType: .rtf)
            }
            if let plain = clip.plainText {
                pb.setString(plain, forType: .string)
            }

        case .color:
            pb.setString(clip.colorHex ?? clip.plainText ?? clip.title, forType: .string)

        case .svg:
            pb.setString(clip.svgMarkup ?? clip.plainText ?? "", forType: .string)

        case .link:
            let urlStr = clip.url ?? clip.plainText ?? clip.title
            pb.setString(urlStr, forType: .string)
            if let url = URL(string: urlStr) {
                pb.setString(url.absoluteString, forType: .URL)
            }

        case .multi:
            let children = (try? database.fetchClips(ids: clip.childIDs)) ?? []
            let joined = children.compactMap { $0.plainText ?? $0.url ?? $0.colorHex ?? $0.title }.joined(separator: "\n")
            pb.setString(joined, forType: .string)

        case .text, .code:
            pb.setString(clip.plainText ?? clip.title, forType: .string)
        }
    }

    /// Pastes a clip into the target application (restoring focus, writing to pasteboard,
    /// sending synthetic ⌘V, and optionally restoring the previous pasteboard).
    public func paste(
        clip: Clip,
        into targetApp: NSRunningApplication?,
        format: CopyFormat = .defaultFormat,
        overrideText: String? = nil,
        forceRestorePasteboard: Bool? = nil
    ) {
        let shouldRestore = forceRestorePasteboard ?? settings.restorePasteboardAfterPaste
        let snapshot = shouldRestore ? captureSnapshot() : nil

        copyToPasteboard(clip: clip, format: format, overrideText: overrideText)

        if let targetApp, targetApp.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            targetApp.activate(options: [])
        }

        // Wait briefly for focus transfer, then synthesize ⌘V
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(70)) { [weak self] in
            Self.postCommandV()
            if let snapshot, let self {
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250)) {
                    self.restoreSnapshot(snapshot)
                }
            }
        }
    }

    /// Sends N synthetic backspace keystrokes followed by pasting `text`, restoring the prior pasteboard.
    public func expandInlineShortcut(
        backspaceCount: Int,
        clip: Clip,
        renderedText: String?,
        trailingTerminator: Character?
    ) {
        let snapshot = captureSnapshot()
        let finalText: String?
        if let renderedText {
            if let term = trailingTerminator {
                finalText = renderedText + String(term)
            } else {
                finalText = renderedText
            }
        } else {
            finalText = nil
        }

        Self.postBackspaces(count: backspaceCount)

        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(30)) { [weak self] in
            guard let self else { return }
            self.copyToPasteboard(clip: clip, format: .defaultFormat, overrideText: finalText)
            Self.postCommandV()
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(220)) {
                self.restoreSnapshot(snapshot)
            }
        }
    }

    // MARK: - Synthetic CGEvent helpers

    public static func postCommandV() {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        let keyV: CGKeyCode = 9
        let down = CGEvent(keyboardEventSource: source, virtualKey: keyV, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: keyV, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    public static func postBackspaces(count: Int) {
        guard count > 0, let source = CGEventSource(stateID: .combinedSessionState) else { return }
        let deleteKey: CGKeyCode = 51
        for _ in 0..<count {
            let down = CGEvent(keyboardEventSource: source, virtualKey: deleteKey, keyDown: true)
            let up = CGEvent(keyboardEventSource: source, virtualKey: deleteKey, keyDown: false)
            down?.post(tap: .cghidEventTap)
            up?.post(tap: .cghidEventTap)
        }
    }

    // MARK: - Snapshot & Restore

    public func captureSnapshot() -> PasteboardSnapshot {
        let pb = NSPasteboard.general
        var savedItems: [[NSPasteboard.PasteboardType: Data]] = []
        for item in pb.pasteboardItems ?? [] {
            var dict: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if type == PasteboardConstants.internalPasteMarker { continue }
                if let data = item.data(forType: type) {
                    dict[type] = data
                }
            }
            if !dict.isEmpty {
                savedItems.append(dict)
            }
        }
        return PasteboardSnapshot(items: savedItems)
    }

    public func restoreSnapshot(_ snapshot: PasteboardSnapshot) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(Data([1]), forType: PasteboardConstants.internalPasteMarker)

        var objects: [NSPasteboardItem] = []
        for itemDict in snapshot.items {
            let pbItem = NSPasteboardItem()
            for (type, data) in itemDict {
                pbItem.setData(data, forType: type)
            }
            objects.append(pbItem)
        }
        if !objects.isEmpty {
            pb.writeObjects(objects)
        }
        monitor?.syncChangeCount()
    }
}
