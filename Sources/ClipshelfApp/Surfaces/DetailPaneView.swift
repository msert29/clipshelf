import SwiftUI
import AppKit
import QuickLookUI
import ClipshelfCore

/// Second black panel sliding directly below the Notch Shelf showing rich type-specific previews,
/// metadata chips, format-converting Copy split button, editing, and Apple Intelligence Summary/Rewrite.
public struct DetailPaneView: View {
    public let clip: Clip
    @ObservedObject public var coordinator: AppCoordinator
    public let onClose: () -> Void

    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    @State private var fullImage: NSImage?
    @State private var isEditing = false
    @State private var editedText = ""
    @State private var aiSummary: String?
    @State private var isSummarizing = false
    @State private var copiedFeedback: String?

    private var effectiveScheme: ColorScheme {
        coordinator.settings.appearance.preferredSwiftUIScheme ?? systemScheme
    }

    private var theme: ClipshelfTheme {
        ClipshelfTheme(colorScheme: effectiveScheme, increaseContrast: colorSchemeContrast == .increased)
    }

    public var body: some View {
        VStack(spacing: 12) {
            headerRow
            Divider().background(Color.white.opacity(0.1))
            detailBody
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(ClipshelfTheme.panelPadding)
        .onAppear(perform: loadClipState)
        .onChange(of: clip.id) { _, _ in loadClipState() }
    }

    // MARK: - Header Row (Chips + Copy Split Button + Edit + Close)

    private var headerRow: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    // Collection chips
                    ForEach(clipCollections) { col in
                        HStack(spacing: 4) {
                            Image(systemName: "folder.fill")
                                .font(.system(size: 10))
                            Text(col.name)
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .background(Capsule().fill(col.colorTint.color))
                    }

                    // Kind chip
                    metaChip(clip.kind.detailChipName, icon: clip.kind.symbolName)

                    // Dimensions chip for images
                    if let px = clip.pixelSize {
                        metaChip(px.formatted)
                    }

                    // Text stats for text/code/richText
                    if let text = clip.plainText, !text.isEmpty,
                       (clip.kind == .text || clip.kind == .richText || clip.kind == .code) {
                        metaChip("\(clip.characterCount) characters")
                        metaChip("\(clip.wordCount) words")
                    } else {
                        metaChip(clip.formattedByteSize)
                    }
                }
            }

            Spacer(minLength: 8)

            // Copy split button (primary Copy + format menu)
            copySplitButton

            // Edit button (for text / code / richText / svg)
            if clip.plainText != nil || clip.svgMarkup != nil {
                Button(action: toggleEditMode) {
                    Circle()
                        .fill(isEditing ? theme.accent : theme.surfaceRaised)
                        .frame(width: 28, height: 28)
                        .overlay(
                            Image(systemName: isEditing ? "checkmark" : "pencil")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isEditing ? "Save edits" : "Edit clip")
            }

            // Close button
            Button(action: onClose) {
                Circle()
                    .fill(theme.surfaceRaised)
                    .frame(width: 28, height: 28)
                    .overlay(
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(theme.textPrimary)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close detail pane")
        }
    }

    private var clipCollections: [ClipCollection] {
        coordinator.collections.filter { clip.collectionIDs.contains($0.id) }
    }

    private func metaChip(_ label: String, icon: String? = nil) -> some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 10))
            }
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
        }
        .foregroundStyle(theme.textSecondary)
        .padding(.horizontal, 9)
        .frame(height: 24)
        .background(Capsule().fill(theme.surfaceRaised))
    }

    private var copySplitButton: some View {
        HStack(spacing: 0) {
            Button(action: {
                coordinator.copyClip(clip, format: .defaultFormat)
                flashCopied("Copied")
            }) {
                Text(copiedFeedback ?? "Copy")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.chipSelectedFG)
                    .padding(.leading, 12)
                    .padding(.trailing, 8)
                    .frame(height: 28)
            }
            .buttonStyle(.plain)

            Divider()
                .frame(height: 14)
                .background(theme.chipSelectedFG.opacity(0.25))

            Menu {
                switch clip.kind {
                case .color:
                    Button("Copy HEX") { copyAndFlash(.colorHex, "HEX") }
                    Button("Copy RGB") { copyAndFlash(.colorRGB, "RGB") }
                    Button("Copy HSL") { copyAndFlash(.colorHSL, "HSL") }
                    Button("Copy CMYK") { copyAndFlash(.colorCMYK, "CMYK") }
                case .svg:
                    Button("Copy SVG Markup") { copyAndFlash(.svgMarkup, "SVG") }
                    Button("Copy as PNG") { copyAndFlash(.svgAsPNG, "PNG") }
                case .richText:
                    Button("Copy Rich Text") { copyAndFlash(.richText, "RTF") }
                    Button("Copy Plain Text") { copyAndFlash(.plainText, "Text") }
                case .image, .screenshot:
                    Button("Copy Image") { copyAndFlash(.defaultFormat, "Image") }
                    if let ocr = clip.ocrText, !ocr.isEmpty {
                        Button("Copy OCR Text") { copyAndFlash(.ocrText, "OCR Text") }
                    }
                    Divider()
                    ForEach(ImageExportFormat.allCases, id: \.self) { fmt in
                        Button("Convert to \(fmt.displayName)") {
                            coordinator.convertImage(clip, to: fmt)
                        }
                    }
                default:
                    Button("Copy Plain Text") { copyAndFlash(.plainText, "Text") }
                    Button("Paste into Previous App") {
                        coordinator.notchController.collapse()
                        coordinator.pasteClipIntoPreviousApp(clip, plainTextOnly: false)
                    }
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(theme.chipSelectedFG)
                    .frame(width: 24, height: 28)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .background(Capsule().fill(theme.chipSelectedBG))
    }

    // MARK: - Body by ClipKind

    @ViewBuilder
    private var detailBody: some View {
        switch clip.kind {
        case .image, .screenshot:
            imageDetailBody
        case .color:
            colorDetailBody
        case .svg:
            svgDetailBody
        case .link:
            linkDetailBody
        case .file, .video, .audio:
            fileDetailBody
        case .multi:
            multiDetailBody
        case .text, .richText, .code:
            textDetailBody
        }
    }

    private var imageDetailBody: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(theme.surfaceSubtle)
                if let fullImage {
                    Image(nsImage: fullImage)
                        .resizable()
                        .scaledToFit()
                        .padding(8)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let ocr = clip.ocrText, !ocr.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("Detected Text", systemImage: "text.viewfinder")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(theme.textSecondary)
                        Spacer()
                        Button("Copy") {
                            copyAndFlash(.ocrText, "OCR")
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .buttonStyle(.plain)
                        .foregroundStyle(theme.accent)
                    }
                    ScrollView {
                        Text(ocr)
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textPrimary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(12)
                .frame(width: 220)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.surfaceRaised))
            }
        }
    }

    private var colorDetailBody: some View {
        let parsed = ColorParser.parse(clip.plainText ?? clip.colorHex ?? "#000000")
            ?? ParsedColor(r: 0, g: 0, b: 0)
        return HStack(spacing: 16) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(parsed.swiftUIColor)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.15), lineWidth: 1)
                )
                .frame(width: 240)

            VStack(spacing: 8) {
                colorCopyRow(label: "Saved", value: clip.plainText ?? parsed.hexString)
                colorCopyRow(label: "HEX", value: parsed.hexString)
                colorCopyRow(label: "RGB", value: parsed.rgbString)
                colorCopyRow(label: "CMYK", value: parsed.cmykString)
                colorCopyRow(label: "HSL", value: parsed.hslString)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func colorCopyRow(label: String, value: String) -> some View {
        Button(action: {
            coordinator.pasteEngine.copyToPasteboard(clip: clip, overrideText: value)
            flashCopied(label)
        }) {
            HStack {
                Text(label)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(theme.textSecondary)
                    .frame(width: 56, alignment: .leading)
                Text(value)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                Spacer()
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textSecondary)
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.surfaceRaised))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Copy \(label) \(value)")
    }

    private var svgDetailBody: some View {
        HStack(spacing: 14) {
            SVGPreviewView(markup: clip.svgMarkup ?? "", backgroundColor: Color(white: 0.90))
                .frame(width: 240)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 6) {
                Text("SVG markup")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(theme.textSecondary)
                if isEditing {
                    TextEditor(text: $editedText)
                        .font(.system(size: 12, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 10).fill(theme.surfaceRaised))
                } else {
                    ScrollView {
                        Text(clip.svgMarkup ?? "")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(theme.textPrimary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(theme.surfaceRaised))
                }
            }
        }
    }

    private var textDetailBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isEditing {
                TextEditor(text: $editedText)
                    .font(clip.kind == .code ? .system(size: 12.5, design: .monospaced) : .system(size: 13.5))
                    .foregroundStyle(theme.textPrimary)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 12).fill(theme.surfaceRaised))
            } else {
                ScrollView {
                    Text(clip.plainText ?? clip.title)
                        .font(clip.kind == .code ? .system(size: 12.5, design: .monospaced) : .system(size: 13.5))
                        .foregroundStyle(theme.textPrimary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .background(RoundedRectangle(cornerRadius: 12).fill(theme.surfaceRaised))
            }

            // Optional Apple Intelligence Summary & Rewrite card (only where available)
            if AppleIntelligenceService.isAvailable {
                appleIntelligenceBar
            }
        }
    }

    @ViewBuilder
    private var appleIntelligenceBar: some View {
        if let summary = aiSummary {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Summary", systemImage: "sparkles")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(theme.accent)
                    Spacer()
                    Button("Copy") {
                        coordinator.pasteEngine.copyToPasteboard(clip: clip, overrideText: summary)
                        flashCopied("Summary")
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.textPrimary)

                    Button(action: { aiSummary = nil }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss summary")
                }
                Text(summary)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.textPrimary)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(theme.surfaceRaised))
        } else {
            HStack(spacing: 8) {
                Button(action: runAISummary) {
                    HStack(spacing: 5) {
                        if isSummarizing {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "sparkles")
                        }
                        Text("Summarize")
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(Capsule().fill(theme.surfaceRaised))
                }
                .buttonStyle(.plain)
                .disabled(isSummarizing)

                Menu {
                    ForEach(AppleIntelligenceRewriteStyle.allCases, id: \.self) { style in
                        Button(style.rawValue) {
                            runAIRewrite(style: style)
                        }
                    }
                } label: {
                    Label("Rewrite", systemImage: "wand.and.stars")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(Capsule().fill(theme.surfaceRaised))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Spacer()
            }
        }
    }

    private var linkDetailBody: some View {
        HStack(spacing: 14) {
            if let fullImage {
                Image(nsImage: fullImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 260)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(clip.linkMeta?.title ?? clip.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                if let urlStr = clip.url {
                    Text(urlStr)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(theme.accent)
                        .textSelection(.enabled)
                    Spacer()
                    if let url = URL(string: urlStr) {
                        Button(action: { NSWorkspace.shared.open(url) }) {
                            Label("Open in Browser", systemImage: "safari")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(theme.chipSelectedFG)
                                .padding(.horizontal, 14)
                                .frame(height: 30)
                                .background(Capsule().fill(theme.chipSelectedBG))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12).fill(theme.surfaceRaised))
        }
    }

    private var fileDetailBody: some View {
        Group {
            if let blobPath = clip.blobPath {
                let fileURL = coordinator.database.blobStore.url(for: blobPath)
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    QuickLookPreviewContainer(url: fileURL)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    missingFilePlaceholder
                }
            } else {
                missingFilePlaceholder
            }
        }
    }

    private var missingFilePlaceholder: some View {
        VStack(spacing: 8) {
            Image(systemName: clip.kind.symbolName)
                .font(.system(size: 36))
                .foregroundStyle(theme.textSecondary)
            Text(clip.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
            Text(clip.formattedByteSize)
                .font(.system(size: 12))
                .foregroundStyle(theme.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 12).fill(theme.surfaceRaised))
    }

    private var multiDetailBody: some View {
        let children = (try? coordinator.database.fetchClips(ids: clip.childIDs)) ?? []
        return ScrollView {
            VStack(spacing: 8) {
                ForEach(children) { child in
                    HStack(spacing: 10) {
                        Image(systemName: child.kind.symbolName)
                            .font(.system(size: 13))
                            .foregroundStyle(theme.textSecondary)
                        Text(child.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(theme.textPrimary)
                            .lineLimit(1)
                        Spacer()
                        Button("Copy") {
                            coordinator.copyClip(child, format: .defaultFormat)
                            flashCopied("Copied")
                        }
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(theme.accent)
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .background(RoundedRectangle(cornerRadius: 10).fill(theme.surfaceRaised))
                }
            }
        }
    }

    // MARK: - Helpers

    private func loadClipState() {
        isEditing = false
        aiSummary = nil
        editedText = clip.svgMarkup ?? clip.plainText ?? ""
        fullImage = nil

        let path = clip.blobPath ?? clip.thumbnailPath
        if let path, (clip.kind.isImageLike || clip.kind == .link) {
            ThumbnailLoader.shared.loadThumbnail(relativePath: path, blobStore: coordinator.database.blobStore, maxPixelSize: 1200) { img in
                self.fullImage = img
            }
        }
    }

    private func toggleEditMode() {
        if isEditing {
            var updated = clip
            if clip.kind == .svg {
                updated.svgMarkup = editedText
            } else {
                updated.plainText = editedText
                updated.title = ClipClassifier.deriveTitle(from: editedText)
            }
            updated.byteSize = Int64(editedText.utf8.count)
            coordinator.updateClip(updated)
            isEditing = false
        } else {
            editedText = clip.svgMarkup ?? clip.plainText ?? ""
            isEditing = true
        }
    }

    private func copyAndFlash(_ format: CopyFormat, _ label: String) {
        coordinator.copyClip(clip, format: format)
        flashCopied(label)
    }

    private func flashCopied(_ text: String) {
        copiedFeedback = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
            copiedFeedback = nil
        }
    }

    private func runAISummary() {
        guard let text = clip.plainText, !text.isEmpty else { return }
        isSummarizing = true
        Task {
            let result = await AppleIntelligenceService.summarize(text)
            await MainActor.run {
                self.aiSummary = result
                self.isSummarizing = false
            }
        }
    }

    private func runAIRewrite(style: AppleIntelligenceRewriteStyle) {
        guard let text = clip.plainText, !text.isEmpty else { return }
        isSummarizing = true
        Task {
            if let rewritten = await AppleIntelligenceService.rewrite(text, style: style) {
                await MainActor.run {
                    var updated = clip
                    updated.plainText = rewritten
                    updated.title = ClipClassifier.deriveTitle(from: rewritten)
                    coordinator.updateClip(updated)
                    self.isSummarizing = false
                }
            } else {
                await MainActor.run { self.isSummarizing = false }
            }
        }
    }
}

/// Native QuickLook preview bridge using `QLPreviewView`.
public struct QuickLookPreviewContainer: NSViewRepresentable {
    public let url: URL

    public func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal)!
        view.autostarts = true
        view.previewItem = url as NSURL
        return view
    }

    public func updateNSView(_ nsView: QLPreviewView, context: Context) {
        nsView.previewItem = url as NSURL
    }
}
