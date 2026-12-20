import XCTest
@testable import ClipshelfCore

final class ClassifierTests: XCTestCase {

    func testHexColorClassificationAndConversion() {
        let hex3 = ClipClassifier.classify(ClassificationInput(plainText: "#0af"))
        XCTAssertEqual(hex3.kind, .color)
        XCTAssertEqual(hex3.colorHex, "#00AAFF")
        XCTAssertEqual(hex3.title, "#00AAFF")

        let hex6 = ClipClassifier.classify(ClassificationInput(plainText: "  #3b82f6 \n"))
        XCTAssertEqual(hex6.kind, .color)
        XCTAssertEqual(hex6.colorHex, "#3B82F6")

        let hex8 = ClipClassifier.classify(ClassificationInput(plainText: "#3B82F680"))
        XCTAssertEqual(hex8.kind, .color)
        XCTAssertEqual(hex8.colorHex, "#3B82F680")

        let rgb = ClipClassifier.classify(ClassificationInput(plainText: "rgb(255, 128, 0)"))
        XCTAssertEqual(rgb.kind, .color)
        XCTAssertEqual(rgb.colorHex, "#FF8000")

        let hsl = ClipClassifier.classify(ClassificationInput(plainText: "hsl(120, 100%, 50%)"))
        XCTAssertEqual(hsl.kind, .color)
        XCTAssertEqual(hsl.colorHex, "#00FF00")

        let parsed = ColorParser.parse("#3B82F6")!
        XCTAssertEqual(parsed.rgbString, "rgb(59, 130, 246)")
        XCTAssertEqual(parsed.hslString, "hsl(217, 91%, 60%)")
        XCTAssertTrue(parsed.cmykString.hasPrefix("cmyk("))
    }

    func testSVGClassification() {
        let markup = #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><circle cx="12" cy="12" r="10"/></svg>"#
        let result = ClipClassifier.classify(ClassificationInput(plainText: markup))
        XCTAssertEqual(result.kind, .svg)
        XCTAssertEqual(result.svgMarkup, markup)
    }

    func testSingleLinkClassification() {
        let result = ClipClassifier.classify(ClassificationInput(plainText: "https://www.apple.com/macos/sonoma/"))
        XCTAssertEqual(result.kind, .link)
        XCTAssertEqual(result.title, "apple.com")
        XCTAssertEqual(result.url, "https://www.apple.com/macos/sonoma/")

        // Multi-word sentence containing a URL should remain plain text
        let prose = ClipClassifier.classify(ClassificationInput(plainText: "Check out https://apple.com later"))
        XCTAssertEqual(prose.kind, .text)
    }

    func testCodeHeuristicAndDevAppClassification() {
        let swiftSnippet = """
        func greet(name: String) -> String {
            let message = "Hello, \\(name)";
            return message;
        }
        """
        let heuristic = ClipClassifier.classify(ClassificationInput(plainText: swiftSnippet, sourceBundleID: "com.apple.Notes"))
        XCTAssertEqual(heuristic.kind, .code)

        let devAppLine = ClipClassifier.classify(ClassificationInput(plainText: "git rebase -i HEAD~3", sourceBundleID: "com.apple.Terminal"))
        XCTAssertEqual(devAppLine.kind, .code)

        let plainSentence = ClipClassifier.classify(ClassificationInput(plainText: "Meeting moved to Thursday at 3pm.", sourceBundleID: "com.apple.mail"))
        XCTAssertEqual(plainSentence.kind, .text)
    }

    func testRichTextAndFileAndMediaClassification() {
        let rtf = ClipClassifier.classify(ClassificationInput(plainText: "Quarterly summary", hasRTF: true))
        XCTAssertEqual(rtf.kind, .richText)

        let imgFile = ClipClassifier.classify(ClassificationInput(fileURLs: [URL(fileURLWithPath: "/tmp/banner.png")]))
        XCTAssertEqual(imgFile.kind, .image)
        XCTAssertEqual(imgFile.title, "banner.png")

        let videoFile = ClipClassifier.classify(ClassificationInput(fileURLs: [URL(fileURLWithPath: "/tmp/demo.mov")]))
        XCTAssertEqual(videoFile.kind, .video)

        let audioFile = ClipClassifier.classify(ClassificationInput(fileURLs: [URL(fileURLWithPath: "/tmp/voice.m4a")]))
        XCTAssertEqual(audioFile.kind, .audio)

        let pdfFile = ClipClassifier.classify(ClassificationInput(fileURLs: [URL(fileURLWithPath: "/tmp/spec.pdf")]))
        XCTAssertEqual(pdfFile.kind, .file)
    }
}
