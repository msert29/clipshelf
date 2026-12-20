import Foundation

public enum TemplateProcessor {
    private static let variableRegex = try! NSRegularExpression(pattern: #"\{([a-zA-Z0-9_]+)\}"#)

    /// Built-in variables resolved automatically without prompting the user.
    public static let automaticVariables: Set<String> = ["date", "clipboard", "your_name"]

    /// Returns ordered unique variable names found in `text` (excluding duplicates).
    public static func extractVariables(from text: String) -> [String] {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = variableRegex.matches(in: text, range: range)
        var seen = Set<String>()
        var ordered: [String] = []
        for match in matches {
            if let r = Range(match.range(at: 1), in: text) {
                let name = String(text[r])
                if seen.insert(name).inserted {
                    ordered.append(name)
                }
            }
        }
        return ordered
    }

    /// Returns variables that need user input in an inline sheet (e.g. `{name}`, `{company}`).
    public static func userPromptVariables(in text: String) -> [String] {
        extractVariables(from: text).filter { !automaticVariables.contains($0) }
    }

    /// Resolves automatic variables and any provided user values into the final string.
    public static func render(
        template: String,
        userValues: [String: String] = [:],
        yourName: String = NSFullUserName(),
        clipboardText: String = "",
        date: Date = Date()
    ) -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .medium
        dateFormatter.timeStyle = .none
        let formattedDate = dateFormatter.string(from: date)

        var values = userValues
        if values["date"] == nil { values["date"] = formattedDate }
        if values["your_name"] == nil { values["your_name"] = yourName }
        if values["clipboard"] == nil { values["clipboard"] = clipboardText }

        var result = template
        let range = NSRange(result.startIndex..<result.endIndex, in: result)
        let matches = variableRegex.matches(in: result, range: range).reversed()
        for match in matches {
            guard let fullRange = Range(match.range, in: result),
                  let keyRange = Range(match.range(at: 1), in: result) else { continue }
            let key = String(result[keyRange])
            if let replacement = values[key] {
                result.replaceSubrange(fullRange, with: replacement)
            }
        }
        return result
    }
}
