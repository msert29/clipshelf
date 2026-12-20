import XCTest
@testable import ClipshelfCore

final class SensitiveDetectorTests: XCTestCase {

    func testPasswordManagerBundleIDsBlocked() {
        XCTAssertNotNil(SensitiveDetector.detect(text: "anything", sourceBundleID: "com.1password.1password"))
        XCTAssertNotNil(SensitiveDetector.detect(text: "anything", sourceBundleID: "com.agilebits.onepassword7"))
        XCTAssertNotNil(SensitiveDetector.detect(text: "anything", sourceBundleID: "com.bitwarden.desktop"))
        XCTAssertNotNil(SensitiveDetector.detect(text: "anything", sourceBundleID: "com.apple.keychainaccess"))
        XCTAssertNil(SensitiveDetector.detect(text: "Hello world", sourceBundleID: "com.apple.TextEdit"))
    }

    func testAPIKeysAndTokensDetected() {
        // Synthetic test fixtures constructed dynamically so GitHub secret scanning does not flag them.
        // AWS Access Key ID
        let fakeAWS = "AKIA" + "IOSFODNN7EXAMPLE"
        XCTAssertEqual(
            SensitiveDetector.detect(text: fakeAWS, sourceBundleID: "")?.category,
            "AWS key"
        )
        // GCP API Key
        let fakeGCP = "AIza" + "SyD-ExampleKey12345678901234567890123"
        XCTAssertEqual(
            SensitiveDetector.detect(text: fakeGCP, sourceBundleID: "")?.category,
            "GCP API key"
        )
        // Stripe live secret key
        let fakeStripe = "sk_" + "live_51H8abcdef1234567890ABCDEF"
        XCTAssertEqual(
            SensitiveDetector.detect(text: fakeStripe, sourceBundleID: "")?.category,
            "Stripe key"
        )
        // GitHub personal access token
        let fakeGitHub = "ghp_" + "1234567890abcdef1234567890abcdef1234"
        XCTAssertEqual(
            SensitiveDetector.detect(text: fakeGitHub, sourceBundleID: "")?.category,
            "GitHub token"
        )
        // OpenAI-style key
        let fakeOpenAI = "sk-" + "proj-AbCdEfGhIjKlMnOpQrStUvWxYz123456"
        XCTAssertEqual(
            SensitiveDetector.detect(text: fakeOpenAI, sourceBundleID: "")?.category,
            "API key"
        )
        // JWT
        let jwt = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9." + "eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkFsaWNlIn0." + "SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c"
        XCTAssertEqual(
            SensitiveDetector.detect(text: jwt, sourceBundleID: "")?.category,
            "JWT token"
        )
        // PEM & OpenSSH Private Keys
        let fakeKey = "-----BEGIN " + "OPENSSH PRIVATE KEY-----\nabc\n-----END " + "OPENSSH PRIVATE KEY-----"
        XCTAssertEqual(
            SensitiveDetector.detect(text: fakeKey, sourceBundleID: "")?.category,
            "Private key"
        )
        // .env secret block
        XCTAssertEqual(
            SensitiveDetector.detect(text: "STRIPE_SECRET_KEY=supersecretvalue12345", sourceBundleID: "")?.category,
            "Environment secret"
        )
    }

    func testCreditCardLuhnDetection() {
        // Valid Visa Luhn test card (4111-1111-1111-1111)
        XCTAssertEqual(
            SensitiveDetector.detect(text: "Card: 4111 1111 1111 1111", sourceBundleID: "")?.category,
            "Credit card"
        )
        // Invalid Luhn (last digit changed from 1 to 2) should NOT trigger
        XCTAssertNil(
            SensitiveDetector.detect(text: "Order ID 4111 1111 1111 1112", sourceBundleID: "")
        )
        // Random 16-digit non-card number should NOT trigger
        XCTAssertNil(
            SensitiveDetector.detect(text: "9999888877776666", sourceBundleID: "")
        )
    }
}
