import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ClipshelfCore

/// Shared visual ClipCard used in the Notch Shelf strip, Quick Paste popover, and Library window.
public struct ClipCardView: View {
    public let clip: Clip
    public let slotNumber: Int?
    public let isSelected: Bool
    public let collections: [ClipCollection]
    public let blobStore: BlobStore
    public let actions: ClipCardActions
    public var fixedSize: CGSize?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isHovered = false
    @State private var thumbnail: NSImage?
    @State private var menuRetainer: NativeClipMenuBuilder?

    public init(
        clip: Clip,
        slotNumber: Int? = nil,
        isSelected: Bool = false,
        collections: [ClipCollection] = [],
        blobStore: BlobStore,
        actions: ClipCardActions = ClipCardActions(),
        fixedSize: CGSize? = nil
    ) {
        self.clip = clip
        self.slotNumber = slotNumber
        self.isSelected = isSelected
        self.collections = collections
        self.blobStore = blobStore
        self.actions = actions
        self.fixedSize = fixedSize
    }

    private var theme: ClipshelfTheme {
        ClipshelfTheme(colorScheme: colorScheme, increaseContrast: colorSchemeContrast == .increased)
    }

    public var body: some View {
        ZStack {
            // Card fill by kind
            cardContent

            // Bottom gradient scrim + title + footer
            VStack {
                // Top hover controls & persistent favorite/pin indicators
                topOverlay
                Spacer(minLength: 0)
                bottomFooterOverlay
            }
        }
        .frame(width: fixedSize?.width, height: fixedSize?.height)
        .aspectRatio(fixedSize == nil ? 1.3 : nil, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: ClipshelfTheme.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: ClipshelfTheme.cardRadius, style: .continuous)
                .strokeBorder(
                    isSelected ? theme.accent : Color.white.opacity(colorScheme == .dark ? 0.08 : 0.12),
                    lineWidth: isSelected ? 2 : 0.75
                )
        )
        .overlay(
            NativeContextMenuOverlay {
                let builder = NativeClipMenuBuilder(clip: clip, collections: collections, actions: actions)
                DispatchQueue.main.async { self.menuRetainer = builder }
                return builder.buildMenu()
            }
        )
        .contentShape(RoundedRectangle(cornerRadius: ClipshelfTheme.cardRadius, style: .continuous))
        .onHover { hovering in
            withAnimation(ClipshelfTheme.hoverFade(reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
        .onTapGesture(count: 2) {
            actions.onPaste(clip, false)
        }
        .onTapGesture(count: 1) {
            actions.onSelect(clip)
        }
        .onDrag {
            makeDragItemProvider()
        }
        .onAppear(perform: loadThumbnailIfNeeded)
        .onChange(of: clip.thumbnailPath) { _, _ in loadThumbnailIfNeeded() }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(clip.kind.displayName), \(clip.title), from \(clip.sourceAppName), \(clip.relativeTimeString())")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: - Kind-Specific Content

    @ViewBuilder
    private var cardContent: some View {
        switch clip.kind {
        case .image, .screenshot:
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .clipped()
            } else {
                theme.surfaceRaised
                    .overlay(
                        Image(systemName: clip.kind.symbolName)
                            .font(.system(size: 26))
                            .foregroundStyle(theme.textSecondary)
                    )
            }

        case .link:
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .clipped()
            } else {
                ZStack(alignment: .topLeading) {
                    theme.surfaceRaised
                    VStack(alignment: .leading, spacing: 6) {
                        Image(systemName: "globe")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(theme.accent)
                        if let pageTitle = clip.linkMeta?.title, !pageTitle.isEmpty {
                            Text(pageTitle)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(theme.textPrimary)
                                .lineLimit(2)
                        } else if let urlStr = clip.url {
                            Text(urlStr)
                                .font(.system(size: 11))
                                .foregroundStyle(theme.textSecondary)
                                .lineLimit(2)
                        }
                    }
                    .padding(12)
                }
            }

        case .color:
            let parsed = clip.colorHex.flatMap(ColorParser.parse)
            ZStack {
                (parsed?.swiftUIColor ?? theme.surfaceRaised)
            }

        case .svg:
            SVGPreviewView(markup: clip.svgMarkup ?? "", backgroundColor: .white)

        case .code:
            ZStack(alignment: .topLeading) {
                theme.surfaceRaised
                Text(clip.plainText ?? clip.title)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(theme.textPrimary.opacity(0.92))
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 11)
                    .padding(.top, 12)
            }

        case .text, .richText:
            ZStack(alignment: .topLeading) {
                theme.surfaceRaised
                Text(clip.plainText ?? clip.title)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(theme.textPrimary.opacity(0.92))
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 11)
                    .padding(.top, 12)
            }

        case .video:
            ZStack {
                if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                        .clipped()
                } else {
                    theme.surfaceRaised
                }
                Circle()
                    .fill(Color.black.opacity(0.6))
                    .frame(width: 34, height: 34)
                    .overlay(
                        Image(systemName: "play.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.white)
                            .offset(x: 1)
                    )
            }

        case .audio:
            ZStack {
                theme.surfaceRaised
                Image(systemName: "waveform")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(theme.textPrimary.opacity(0.75))
            }

        case .file:
            ZStack {
                theme.surfaceRaised
                if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .scaledToFit()
                        .padding(.horizontal, 18)
                        .padding(.top, 10)
                        .padding(.bottom, 34)
                } else {
                    Image(systemName: "doc.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(theme.textSecondary)
                }
            }

        case .multi:
            ZStack {
                theme.surfaceRaised
                // Stacked-cards visual metaphor
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 84, height: 50)
                    .offset(x: 7, y: -12)
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(0.14))
                    .frame(width: 84, height: 50)
                    .offset(x: 0, y: -8)
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(0.22))
                    .frame(width: 84, height: 50)
                    .offset(x: -7, y: -4)
                    .overlay(
                        Text("\(max(clip.childIDs.count, 2)) items")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .offset(x: -7, y: -4)
                    )
            }
        }
    }

    // MARK: - Top Hover Controls

    private var topOverlay: some View {
        HStack(spacing: 5) {
            // Top-left kind icon (on hover only)
            if isHovered {
                Circle()
                    .fill(Color.black.opacity(0.5))
                    .frame(width: ClipshelfTheme.hoverControlSize, height: ClipshelfTheme.hoverControlSize)
                    .overlay(
                        Image(systemName: clip.kind.symbolName)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                    )
                    .transition(.opacity)
            }

            if clip.isPinned {
                Circle()
                    .fill(Color.black.opacity(0.5))
                    .frame(width: 22, height: 22)
                    .overlay(
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.white)
                    )
            }

            if let trigger = clip.inlineTrigger, !trigger.isEmpty {
                Text(trigger)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.black.opacity(0.62)))
            }

            Spacer(minLength: 4)

            // Top-right delete (hover only) + favorite (hover or always when favorited)
            if isHovered {
                Button(action: { actions.onDelete(clip) }) {
                    Circle()
                        .fill(Color.black.opacity(0.5))
                        .frame(width: ClipshelfTheme.hoverControlSize, height: ClipshelfTheme.hoverControlSize)
                        .overlay(
                            Image(systemName: "trash")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.white)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete clip")
                .transition(.opacity)
            }

            if isHovered || clip.isFavorite {
                Button(action: { actions.onToggleFavorite(clip) }) {
                    Circle()
                        .fill(Color.black.opacity(0.5))
                        .frame(width: ClipshelfTheme.hoverControlSize, height: ClipshelfTheme.hoverControlSize)
                        .overlay(
                            Image(systemName: clip.isFavorite ? "star.fill" : "star")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(clip.isFavorite ? .yellow : .white)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(clip.isFavorite ? "Remove from favorites" : "Add to favorites")
            }
        }
        .padding(7)
    }

    // MARK: - Bottom Scrim, Title & Footer

    private var bottomFooterOverlay: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(displayTitle)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)

            HStack(spacing: 4) {
                Image(nsImage: AppIconCache.shared.icon(for: clip.sourceBundleID))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 14, height: 14)
                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))

                Text(clip.relativeTimeString())
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(0.82))
                    .lineLimit(1)

                Spacer(minLength: 4)

                if let slot = clip.keyboardSlot ?? slotNumber {
                    Text("^⌘\(slot)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.black.opacity(0.55)))
                } else {
                    Text(clip.formattedByteSize)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.82))
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
        .padding(.top, 22)
        .background(
            LinearGradient(
                colors: [Color.black.opacity(0.0), Color.black.opacity(0.72)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private var displayTitle: String {
        switch clip.kind {
        case .color:
            return clip.colorHex ?? clip.title
        case .multi:
            return "\(max(clip.childIDs.count, 2)) items"
        case .link:
            return clip.linkMeta?.domain ?? clip.title
        default:
            return clip.title
        }
    }

    // MARK: - Thumbnail Loading

    private func loadThumbnailIfNeeded() {
        let path = clip.thumbnailPath ?? (clip.kind.isImageLike ? clip.blobPath : nil)
        guard let path else {
            thumbnail = nil
            return
        }
        ThumbnailLoader.shared.loadThumbnail(relativePath: path, blobStore: blobStore, maxPixelSize: 512) { img in
            self.thumbnail = img
        }
    }

    // MARK: - Real Data Drag Out (NSItemProvider / PNG file export)

    private func makeDragItemProvider() -> NSItemProvider {
        switch clip.kind {
        case .image, .screenshot:
            if let blobPath = clip.blobPath {
                let sourceURL = blobStore.url(for: blobPath)
                let suggestedName = sanitizedFilename(clip.title, defaultExt: "png")
                let provider = NSItemProvider()
                provider.suggestedName = suggestedName

                // Register real PNG file representation so dragging to Desktop creates a real PNG file
                provider.registerFileRepresentation(
                    forTypeIdentifier: UTType.png.identifier,
                    fileOptions: [],
                    visibility: .all
                ) { completion in
                    let tempDir = FileManager.default.temporaryDirectory
                        .appendingPathComponent("ClipshelfDrag-\(UUID().uuidString)", isDirectory: true)
                    try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                    let exportURL = tempDir.appendingPathComponent(suggestedName)

                    if sourceURL.pathExtension.lowercased() == "png" {
                        try? FileManager.default.copyItem(at: sourceURL, to: exportURL)
                        completion(exportURL, true, nil)
                    } else if let converted = try? ImageProcessor.convert(imageURL: sourceURL, to: .png) {
                        try? converted.data.write(to: exportURL)
                        completion(exportURL, true, nil)
                    } else {
                        try? FileManager.default.copyItem(at: sourceURL, to: exportURL)
                        completion(exportURL, true, nil)
                    }
                    return nil
                }
                return provider
            }
            return NSItemProvider(object: clip.title as NSString)

        case .file, .video, .audio:
            if let blobPath = clip.blobPath {
                let fileURL = blobStore.url(for: blobPath)
                if let provider = NSItemProvider(contentsOf: fileURL) {
                    return provider
                }
            }
            return NSItemProvider(object: clip.title as NSString)

        case .color:
            let hex = clip.colorHex ?? clip.title
            return NSItemProvider(object: hex as NSString)

        case .svg:
            let markup = clip.svgMarkup ?? clip.plainText ?? ""
            let provider = NSItemProvider(object: markup as NSString)
            provider.suggestedName = sanitizedFilename(clip.title, defaultExt: "svg")
            return provider

        case .link:
            let urlStr = clip.url ?? clip.plainText ?? clip.title
            if let url = URL(string: urlStr) {
                return NSItemProvider(object: url as NSURL)
            }
            return NSItemProvider(object: urlStr as NSString)

        default:
            let text = clip.plainText ?? clip.title
            return NSItemProvider(object: text as NSString)
        }
    }

    private func sanitizedFilename(_ raw: String, defaultExt: String) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let base = cleaned.isEmpty ? "Clipshelf-Clip" : cleaned
        if base.lowercased().hasSuffix(".\(defaultExt)") {
            return base
        }
        return "\(base).\(defaultExt)"
    }
}
