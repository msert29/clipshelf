import Foundation

public struct SensitiveMatch: Equatable, Sendable {
    public let category: String

    public init(category: String) {
        self.category = category
    }
}

public enum SensitiveDetector {
    public static let passwordManagerBundleIDs: Set<String> = [
        "com.1password.1password",
        "com.1password.1password7",
        "com.agilebits.onepassword7",
        "com.agilebits.onepassword-osx",
        "com.bitwarden.desktop",
        "com.apple.keychainaccess",
        "com.apple.Passwords",
        "org.keepassxc.keepassxc",
        "com.lastpass.LastPass",
        "com.dashlane.Dashlane"
    ]

    private struct PatternRule {
        let category: String
        let regex: NSRegularExpression
    }

    private static let rules: [PatternRule] = {
        let specs: [(String, String, NSRegularExpression.Options)] = [
            // Private keys (PEM / SSH)
            ("Private key", #"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----"#, []),
            // AWS Access Key IDs (AKIA / ASIA / ABIA / ACCA)
            ("AWS key", #"\b(A3T[A-Z0-9]|AKIA|AGPA|AIDA|AROA|AIPA|ANPA|ANVA|ASIA)[A-Z0-9]{16}\b"#, []),
            // GCP API keys (standard 39 chars: AIza + 35 chars)
            ("GCP API key", #"\bAIza[0-9A-Za-z\-_]{35,}\b"#, []),
            // Stripe keys
            ("Stripe key", #"\b(?:sk|rk|pk)_(?:live|test)_[0-9a-zA-Z]{16,}\b"#, []),
            // GitHub tokens
            ("GitHub token", #"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9_]{20,}\b|\bgithub_pat_[A-Za-z0-9_]{22,}\b"#, []),
            // OpenAI / Anthropic style keys
            ("API key", #"\bsk-(?:proj-|ant-|live-|test-)?[A-Za-z0-9\-_]{20,}\b"#, []),
            // JWTs
            ("JWT token", #"\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b"#, []),
            // .env style secret blocks
            (
                "Environment secret",
                ##"(?m)^(?:export\s+)?[A-Z0-9_]*(?:SECRET|TOKEN|PASSWORD|PASSWD|API_KEY|PRIVATE_KEY|ACCESS_KEY|AUTH_KEY|CLIENT_SECRET|CREDENTIAL|DATABASE_URL)[A-Z0-9_]*\s*=\s*['"]?[^\s'"#]{8,}['"]?"##,
                [.caseInsensitive]
            )
        ]

        return specs.compactMap { category, pattern, options in
            guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
            return PatternRule(category: category, regex: regex)
        }
    }()

    // Candidate 13-19 digit sequences separated optionally by spaces or hyphens
    private static let cardCandidateRegex = try! NSRegularExpression(
        pattern: #"(?<!\d)(?:\d[ -]?){13,19}(?!\d)"#
    )

    public static func detect(text: String?, sourceBundleID: String) -> SensitiveMatch? {
        if isPasswordManager(bundleID: sourceBundleID) {
            return SensitiveMatch(category: "password manager item")
        }

        guard let text, !text.isEmpty else { return nil }
        // Bound scanning length to keep capture fast on huge text blobs
        let scanText = text.count > 65_536 ? String(text.prefix(65_536)) : text
        let nsRange = NSRange(scanText.startIndex..<scanText.endIndex, in: scanText)

        for rule in rules {
            if rule.regex.firstMatch(in: scanText, range: nsRange) != nil {
                return SensitiveMatch(category: rule.category)
            }
        }

        if containsValidCreditCard(in: scanText) {
            return SensitiveMatch(category: "Credit card")
        }

        return nil
    }

    public static func isPasswordManager(bundleID: String) -> Bool {
        let lower = bundleID.lowercased()
        if passwordManagerBundleIDs.contains(where: { $0.lowercased() == lower }) {
            return true
        }
        return lower.hasPrefix("com.1password.") ||
            lower.hasPrefix("com.agilebits.") ||
            lower.contains("bitwarden") ||
            lower.contains("keepass")
    }

    public static func containsValidCreditCard(in text: String) -> Bool {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = cardCandidateRegex.matches(in: text, range: range)
        for match in matches {
            guard let swiftRange = Range(match.range, in: text) else { continue }
            let digits = text[swiftRange].filter(\.isNumber)
            guard (13...19).contains(digits.count) else { continue }
            // Avoid matching all-zeros or obvious non-card sequences like timestamps
            if Set(digits).count <= 1 { continue }
            if passesLuhn(digits) && matchesKnownCardPrefix(digits) {
                return true
            }
        }
        return false
    }

    public static func passesLuhn(_ digits: String) -> Bool {
        let nums = digits.compactMap { $0.wholeNumberValue }
        guard nums.count == digits.count, nums.count >= 13 else { return false }

        var sum = 0
        let reversed = nums.reversed()
        for (idx, digit) in reversed.enumerated() {
            if idx % 2 == 1 {
                let doubled = digit * 2
                sum += doubled > 9 ? doubled - 9 : doubled
            } else {
                sum += digit
            }
        }
        return sum % 10 == 0
    }

    private static func matchesKnownCardPrefix(_ digits: String) -> Bool {
        // Visa (4), Mastercard (51-55, 2221-2720), Amex (34, 37), Discover (6011, 65, 644-649), JCB (35), Diners (300-305, 36, 38)
        if digits.hasPrefix("4") && (digits.count == 13 || digits.count == 16 || digits.count == 19) { return true }
        if (digits.hasPrefix("34") || digits.hasPrefix("37")) && digits.count == 15 { return true }
        if let first2 = Int(digits.prefix(2)), (51...55).contains(first2), digits.count == 16 { return true }
        if let first4 = Int(digits.prefix(4)), (2221...2720).contains(first4), digits.count == 16 { return true }
        if (digits.hasPrefix("6011") || digits.hasPrefix("65")) && (16...19).contains(digits.count) { return true }
        if let first3 = Int(digits.prefix(3)), (644...649).contains(first3), (16...19).contains(digits.count) { return true }
        if digits.hasPrefix("35") && (16...19).contains(digits.count) { return true }
        if (digits.hasPrefix("36") || digits.hasPrefix("38")) && digits.count == 14 { return true }
        if let first3 = Int(digits.prefix(3)), (300...305).contains(first3), digits.count == 14 { return true }
        return false
    }
}
