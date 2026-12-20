import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

public enum AppleIntelligenceRewriteStyle: String, CaseIterable, Sendable {
    case concise = "Make Concise"
    case proofread = "Proofread"
    case professional = "Professional"
    case keyPoints = "Key Points"
}

/// Wrapper around Apple's on-device Foundation Models framework (macOS 26+ where available).
/// Only surfaces UI affordances when Apple Intelligence is available on the user's Mac.
public enum AppleIntelligenceService {
    public static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability {
                return true
            }
        }
        #endif
        return false
    }

    public static func summarize(_ text: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability else { return nil }
            let trimmed = String(text.prefix(6000))
            do {
                let session = LanguageModelSession(
                    instructions: "Summarize clipboard text in 1 to 2 concise sentences without preamble."
                )
                let response = try await session.respond(to: trimmed)
                return response.content.trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                return nil
            }
        }
        #endif
        return nil
    }

    public static func rewrite(_ text: String, style: AppleIntelligenceRewriteStyle) async -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability else { return nil }
            let trimmed = String(text.prefix(6000))
            let instruction: String
            switch style {
            case .concise:
                instruction = "Rewrite the following text to be shorter and clearer. Return only the rewritten text."
            case .proofread:
                instruction = "Fix spelling, grammar, and punctuation while preserving tone and meaning. Return only the corrected text."
            case .professional:
                instruction = "Rewrite the following text in a clear, professional tone. Return only the rewritten text."
            case .keyPoints:
                instruction = "Extract the key points of the following text as concise bullet points."
            }
            do {
                let session = LanguageModelSession(instructions: instruction)
                let response = try await session.respond(to: trimmed)
                return response.content.trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                return nil
            }
        }
        #endif
        return nil
    }
}
