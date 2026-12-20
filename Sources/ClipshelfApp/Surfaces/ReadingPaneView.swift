import SwiftUI
import AppKit
import ClipshelfCore

/// Library Reading Pane (Section 5.3): toolbar with ★, 📌, ⚙ adjust, ⋯, `Aa Copy text` capsule,
/// primary white `Copy` capsule, comfortable white "paper" sheet for text, and a bottom filmstrip of neighbors.
public struct ReadingPaneView: View {
    public let clip: Clip
    public let neighbors: [Clip]
    @ObservedObject public var coordinator: AppCoordinator
    public let onClose: () -> Void
    public let onSelectNeighbor: (Clip) -> Void

    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    @State private var fullImage: NSImage?
    @State private var fontSize: CGFloat = 15
    @State private var copiedLabel: String?

    private var effectiveScheme: ColorScheme {
        coordinator.settings.appearance.preferredSwiftUIScheme ?? systemScheme
    }

    private var theme: ClipshelfTheme {
        ClipshelfTheme(colorScheme: effectiveScheme, increaseContrast: colorSchemeContrast == .increased)
    }

    public var body: some View {
        VStack(spacing: 0) {
            readingToolbar
            Divider()
            readingContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            neighborFilmstrip
        }
        .background(theme.panelBG)
        .onAppear(perform: loadImage)
        .onChange(of: clip.id) { _, _ in loadImage() }
    }

    private var readingToolbar: some View {
        HStack(spacing: 10) {
            Button(action: onClose) {
                Label("Back", systemImage: "chevron.left")
                    .font(.system(size: 12.5, weight: .medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(theme.textPrimary)

            Image(nsImage: AppIconCache.shared.icon(for: clip.sourceBundleID))
                .resizable()
                .frame(width: 16, height: 16)
                .clipShape(RoundedRectangle(cornerRadius: 3))

            Text(clip.title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
                .lineLimit(1)

            Spacer()

            // ★ Favorite
            Button(action: { coordinator.toggleFavorite(clip) }) {
                Image(systemName: clip.isFavorite ? "star.fill" : "star")
                    .foregroundStyle(clip.isFavorite ? .yellow : theme.textPrimary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Favorite")

            // 📌 Pin
            Button(action: { coordinator.togglePin(clip) }) {
                Image(systemName: clip.isPinned ? "pin.fill" : "pin")
                    .foregroundStyle(clip.isPinned ? theme.accent : theme.textPrimary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Pin")

            // ⚙ Adjust text size / image options
            Menu {
                Button("Larger Text") { fontSize = min(24, fontSize + 2) }
                Button("Smaller Text") { fontSize = max(11, fontSize - 2) }
                Button("Reset Text Size") { fontSize = 15 }
                if clip.kind.isImageLike {
                    Divider()
                    Button("Resize 50%") { coordinator.resizeImage(clip, scale: 0.5) }
                    Button("Remove Background") { coordinator.removeBackground(for: clip) }
                }
            } label: {
                Image(systemName: "gearshape")
                    .foregroundStyle(theme.textPrimary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("Adjust")

            // ⋯ More menu
            Menu {
                Menu("Collection") {
                    ForEach(coordinator.collections) { col in
                        Button(col.name) { coordinator.toggleCollection(col, for: clip) }
                    }
                }
                Button("Add Inline Shortcut…") {
                    coordinator.notchController.showInlineSheet(.addInlineShortcut(clip))
                }
                Button("Pick Reminder…") {
                    coordinator.notchController.showInlineSheet(.pickReminderDate(clip))
                }
                Divider()
                Button("Delete", role: .destructive) {
                    coordinator.deleteClips([clip])
                    onClose()
                }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(theme.textPrimary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("More actions")

            // Aa Copy text capsule
            if clip.plainText != nil || clip.ocrText != nil {
                Button(action: {
                    let format: CopyFormat = clip.ocrText != nil && clip.plainText == nil ? .ocrText : .plainText
                    coordinator.copyClip(clip, format: format)
                    flash("Copied text")
                }) {
                    Text("Aa Copy text")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background(Capsule().fill(theme.surfaceRaised))
                }
                .buttonStyle(.plain)
            }

            // Primary white Copy capsule
            Button(action: {
                coordinator.copyClip(clip, format: .defaultFormat)
                flash("Copied")
            }) {
                Text(copiedLabel ?? "Copy")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 14)
                    .frame(height: 28)
                    .background(Capsule().fill(Color.white))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(theme.panelBG)
    }

    @ViewBuilder
    private var readingContent: some View {
        switch clip.kind {
        case .text, .richText, .code:
            ScrollView {
                // Comfortable white "paper" reading sheet per Section 5.3
                VStack(alignment: .leading, spacing: 14) {
                    Text(clip.plainText ?? clip.title)
                        .font(clip.kind == .code
                              ? .system(size: fontSize - 1, design: .monospaced)
                              : .system(size: fontSize, weight: .regular))
                        .foregroundStyle(Color(white: 0.10))
                        .lineSpacing(5)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(32)
                .frame(maxWidth: 680)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white)
                        .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
                )
                .padding(28)
                .frame(maxWidth: .infinity)
            }

        case .image, .screenshot:
            ZStack {
                if let fullImage {
                    Image(nsImage: fullImage)
                        .resizable()
                        .scaledToFit()
                        .padding(24)
                } else {
                    ProgressView()
                }
            }

        case .color:
            let parsed = ColorParser.parse(clip.plainText ?? clip.colorHex ?? "#000000") ?? ParsedColor(r: 0, g: 0, b: 0)
            VStack(spacing: 18) {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(parsed.swiftUIColor)
                    .frame(width: 280, height: 180)
                VStack(spacing: 8) {
                    Text("HEX: \(parsed.hexString)")
                    Text("RGB: \(parsed.rgbString)")
                    Text("CMYK: \(parsed.cmykString)")
                    Text("HSL: \(parsed.hslString)")
                }
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(theme.textPrimary)
            }
            .padding(28)

        case .svg:
            VStack(spacing: 16) {
                SVGPreviewView(markup: clip.svgMarkup ?? "", backgroundColor: Color(white: 0.92))
                    .frame(height: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                ScrollView {
                    Text(clip.svgMarkup ?? "")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(theme.textPrimary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                }
                .background(RoundedRectangle(cornerRadius: 12).fill(theme.surfaceRaised))
            }
            .padding(24)

        default:
            DetailPaneView(clip: clip, coordinator: coordinator, onClose: onClose)
        }
    }

    private var neighborFilmstrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 8) {
                ForEach(neighbors.prefix(40)) { item in
                    ClipCardView(
                        clip: item,
                        slotNumber: nil,
                        isSelected: item.id == clip.id,
                        collections: coordinator.collections,
                        blobStore: coordinator.database.blobStore,
                        actions: ClipCardActions(
                            onSelect: { onSelectNeighbor($0) },
                            onOpen: { onSelectNeighbor($0) },
                            onPaste: { clip, _ in onSelectNeighbor(clip) }
                        ),
                        fixedSize: CGSize(width: 112, height: 76)
                    )
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(height: 98)
        .background(theme.surfaceSubtle)
    }

    private func loadImage() {
        fullImage = nil
        if clip.kind.isImageLike, let path = clip.blobPath ?? clip.thumbnailPath {
            ThumbnailLoader.shared.loadThumbnail(relativePath: path, blobStore: coordinator.database.blobStore, maxPixelSize: 2048) { img in
                self.fullImage = img
            }
        }
    }

    private func flash(_ label: String) {
        copiedLabel = label
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
            copiedLabel = nil
        }
    }
}
