import Foundation

public struct ClassificationInput: Sendable {
    public var plainText: String?
    public var hasRTF: Bool
    public var hasImageData: Bool
    public var isScreenshotFile: Bool
    public var fileURLs: [URL]
    public var sourceBundleID: String

    public init(
        plainText: String? = nil,
        hasRTF: Bool = false,
        hasImageData: Bool = false,
        isScreenshotFile: Bool = false,
        fileURLs: [URL] = [],
        sourceBundleID: String = ""
    ) {
        self.plainText = plainText
        self.hasRTF = hasRTF
        self.hasImageData = hasImageData
        self.isScreenshotFile = isScreenshotFile
        self.fileURLs = fileURLs
        self.sourceBundleID = sourceBundleID
    }
}

public struct ClassificationResult: Equatable, Sendable {
    public var kind: ClipKind
    public var title: String
    public var colorHex: String?
    public var url: String?
    public var svgMarkup: String?

    public init(
        kind: ClipKind,
        title: String,
        colorHex: String? = nil,
        url: String? = nil,
        svgMarkup: String? = nil
    ) {
        self.kind = kind
        self.title = title
        self.colorHex = colorHex
        self.url = url
        self.svgMarkup = svgMarkup
    }
}

public enum ClipClassifier {
    public static let devAppBundleIDs: Set<String> = [
        "com.apple.dt.Xcode",
        "com.microsoft.VSCode",
        "com.microsoft.VSCodeInsiders",
        "com.todesktop.230313mzl4w4u92", // Cursor
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "dev.warp.Warp-Stable",
        "com.mitchellh.ghostty",
        "dev.zed.Zed",
        "com.sublimetext.4",
        "com.sublimetext.3",
        "com.jetbrains.intellij",
        "com.jetbrains.intellij.ce",
        "com.jetbrains.pycharm",
        "com.jetbrains.pycharm.ce",
        "com.jetbrains.WebStorm",
        "com.jetbrains.goland",
        "com.jetbrains.CLion",
        "com.jetbrains.rider",
        "com.jetbrains.rubymine",
        "com.jetbrains.PhpStorm",
        "com.jetbrains.datagrip"
    ]

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "webp", "gif", "tiff", "tif", "bmp", "avif"
    ]
    private static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "mkv", "avi", "webm", "wmv"
    ]
    private static let audioExtensions: Set<String> = [
        "mp3", "m4a", "wav", "aac", "flac", "ogg", "aiff", "opus"
    ]

    public static func classify(_ input: ClassificationInput) -> ClassificationResult {
        // 1. File URLs take precedence if present
        if let firstFile = input.fileURLs.first {
            let ext = firstFile.pathExtension.lowercased()
            let filename = firstFile.lastPathComponent

            if ext == "svg" {
                let markup = (try? String(contentsOf: firstFile, encoding: .utf8)) ?? input.plainText
                return ClassificationResult(kind: .svg, title: filename, svgMarkup: markup)
            }
            if input.isScreenshotFile {
                return ClassificationResult(kind: .screenshot, title: filename)
            }
            if imageExtensions.contains(ext) {
                return ClassificationResult(kind: .image, title: filename)
            }
            if videoExtensions.contains(ext) {
                return ClassificationResult(kind: .video, title: filename)
            }
            if audioExtensions.contains(ext) {
                return ClassificationResult(kind: .audio, title: filename)
            }
            return ClassificationResult(kind: .file, title: filename)
        }

        // 2. Direct image / screenshot data on pasteboard
        if input.hasImageData && (input.plainText == nil || input.plainText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true) {
            return ClassificationResult(
                kind: input.isScreenshotFile ? .screenshot : .image,
                title: input.isScreenshotFile ? "Screenshot" : "Image"
            )
        }

        // 3. Text-based classification
        if let text = input.plainText {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

            // Color check
            if let parsedColor = ColorParser.parse(trimmed) {
                return ClassificationResult(
                    kind: .color,
                    title: parsedColor.hexString,
                    colorHex: parsedColor.hexString
                )
            }

            // SVG check
            if isSVGMarkup(trimmed) {
                return ClassificationResult(
                    kind: .svg,
                    title: "SVG Graphic",
                    svgMarkup: trimmed
                )
            }

            // Single URL link check
            if let urlObj = parseSingleURL(trimmed) {
                let host = urlObj.host?.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression) ?? trimmed
                return ClassificationResult(
                    kind: .link,
                    title: host,
                    url: urlObj.absoluteString
                )
            }

            // Code heuristic or dev app
            if isLikelyCode(trimmed, sourceBundleID: input.sourceBundleID) {
                return ClassificationResult(
                    kind: .code,
                    title: deriveTitle(from: trimmed)
                )
            }

            // Rich text vs plain text
            if input.hasRTF {
                return ClassificationResult(
                    kind: .richText,
                    title: deriveTitle(from: trimmed)
                )
            }

            return ClassificationResult(
                kind: .text,
                title: deriveTitle(from: trimmed)
            )
        }

        // Fallback if image data was present with empty text
        if input.hasImageData {
            return ClassificationResult(
                kind: input.isScreenshotFile ? .screenshot : .image,
                title: input.isScreenshotFile ? "Screenshot" : "Image"
            )
        }

        return ClassificationResult(kind: .text, title: "Untitled Clip")
    }

    public static func isSVGMarkup(_ trimmed: String) -> Bool {
        let lower = trimmed.lowercased()
        if lower.hasPrefix("<svg") && lower.contains("</svg>") {
            return true
        }
        if lower.hasPrefix("<svg") && lower.contains(">") {
            return true
        }
        if lower.hasPrefix("<?xml") && lower.contains("<svg") {
            return true
        }
        return false
    }

    public static func parseSingleURL(_ trimmed: String) -> URL? {
        guard !trimmed.isEmpty,
              !trimmed.contains("\n"),
              !trimmed.contains(" "),
              !trimmed.contains("\t") else {
            return nil
        }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host,
              host.contains(".") || host == "localhost" else {
            return nil
        }
        return url
    }

    public static func isLikelyCode(_ text: String, sourceBundleID: String) -> Bool {
        guard !text.isEmpty else { return false }

        // Spec: code heuristic OR source app in the dev-app list (Xcode, VS Code, Terminal, iTerm, Cursor, JetBrains)
        let isDevApp = devAppBundleIDs.contains(sourceBundleID) ||
            sourceBundleID.hasPrefix("com.jetbrains.")
        if isDevApp {
            return true
        }

        let lines = text.components(separatedBy: .newlines)
        let nonEmptyLines = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }

        var score = 0

        // Structural tokens
        let syntaxTokens = [
            "func ", "struct ", "class ", "enum ", "protocol ", "import ", "return ",
            "const ", "let ", "var ", "def ", "async ", "await ", "=>", "->", "::",
            "#!/", "package ", "public ", "private ", "interface ", "export ",
            "SELECT ", "INSERT ", "CREATE TABLE", "if (", "for (", "while ("
        ]
        for token in syntaxTokens where text.contains(token) {
            score += 2
        }

        // Braces, semicolons, and brackets density
        let braceCount = text.filter { "{}[]();".contains($0) }.count
        if braceCount >= 4 {
            score += 2
        }
        if nonEmptyLines.count >= 2 {
            let semicolonLines = nonEmptyLines.filter { $0.trimmingCharacters(in: .whitespaces).hasSuffix(";") }.count
            if Double(semicolonLines) / Double(nonEmptyLines.count) >= 0.4 {
                score += 3
            }

            let indentedLines = nonEmptyLines.filter { $0.hasPrefix("  ") || $0.hasPrefix("\t") }.count
            if Double(indentedLines) / Double(nonEmptyLines.count) >= 0.35 && braceCount >= 2 {
                score += 2
            }
        }

        // JSON object/array detection
        if (text.hasPrefix("{") && text.hasSuffix("}")) || (text.hasPrefix("[") && text.hasSuffix("]")) {
            if text.contains("\":") || text.contains("\": ") {
                score += 4
            }
        }

        return score >= 4
    }

    public static func deriveTitle(from text: String) -> String {
        let firstLine = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? "Untitled Clip"
        if firstLine.count > 120 {
            return String(firstLine.prefix(117)) + "..."
        }
        return firstLine
    }
}
