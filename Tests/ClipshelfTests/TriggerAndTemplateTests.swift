import XCTest
@testable import ClipshelfCore

final class TriggerAndTemplateTests: XCTestCase {

    func testInlineTriggerMatchesOnTerminatorAndCountsBackspaces() {
        let matcher = InlineTriggerMatcher(triggers: [";welcome", ";sig"])

        var lastMatch: TriggerMatchResult?
        for ch in "Hello ;welcome " {
            if let m = matcher.appendCharacter(ch) {
                lastMatch = m
            }
        }
        XCTAssertEqual(lastMatch?.trigger, ";welcome")
        XCTAssertEqual(lastMatch?.terminator, " ")
        // ";welcome" (8) + " " (1) = 9 backspaces
        XCTAssertEqual(lastMatch?.backspaceCount, 9)
        XCTAssertEqual(matcher.buffer, "")
    }

    func testRollingBufferLengthAndResetAndBackspace() {
        let matcher = InlineTriggerMatcher(triggers: [";hi"], maxBufferLength: 32)
        for ch in String(repeating: "a", count: 50) {
            _ = matcher.appendCharacter(ch)
        }
        XCTAssertEqual(matcher.buffer.count, 32)

        matcher.reset()
        XCTAssertEqual(matcher.buffer, "")

        // Typing `;hix` then backspace then space should match `;hi`
        for ch in ";hix" {
            XCTAssertNil(matcher.appendCharacter(ch))
        }
        matcher.handleBackspace()
        let match = matcher.appendCharacter(" ")
        XCTAssertEqual(match?.trigger, ";hi")
        XCTAssertEqual(match?.backspaceCount, 4)
    }

    func testTemplateVariableExtractionAndRendering() {
        let template = "Hi {name}, thanks for reaching out on {date}. Best, {your_name}. Ref: {clipboard}"
        XCTAssertEqual(TemplateProcessor.extractVariables(from: template), ["name", "date", "your_name", "clipboard"])
        XCTAssertEqual(TemplateProcessor.userPromptVariables(in: template), ["name"])

        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
        let rendered = TemplateProcessor.render(
            template: template,
            userValues: ["name": "Ada"],
            yourName: "Grace",
            clipboardText: "INV-42",
            date: fixedDate
        )
        XCTAssertTrue(rendered.hasPrefix("Hi Ada, thanks for reaching out on "))
        XCTAssertTrue(rendered.contains("Best, Grace."))
        XCTAssertTrue(rendered.hasSuffix("Ref: INV-42"))
    }
}
