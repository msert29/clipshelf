import Foundation

public struct TriggerMatchResult: Equatable, Sendable {
    public let trigger: String
    public let terminator: Character
    public let backspaceCount: Int

    public init(trigger: String, terminator: Character, backspaceCount: Int) {
        self.trigger = trigger
        self.terminator = terminator
        self.backspaceCount = backspaceCount
    }
}

/// Pure rolling-buffer state machine for inline text shortcut expansion (e.g. `;welcome `).
/// Keeps the last 32 typed characters and clears on clicks, app switches, or navigation keys.
public final class InlineTriggerMatcher {
    public let maxBufferLength: Int
    public private(set) var buffer: String = ""
    public var triggers: Set<String>
    public var terminatorConfig: InlineTerminatorConfig

    public init(
        triggers: Set<String> = [],
        terminatorConfig: InlineTerminatorConfig = InlineTerminatorConfig(),
        maxBufferLength: Int = 32
    ) {
        self.triggers = triggers
        self.terminatorConfig = terminatorConfig
        self.maxBufferLength = maxBufferLength
    }

    public func reset() {
        buffer.removeAll(keepingCapacity: true)
    }

    public func handleBackspace() {
        if !buffer.isEmpty {
            buffer.removeLast()
        }
    }

    /// Processes a single typed character. Returns a `TriggerMatchResult` when the buffer
    /// immediately before `char` ended with a registered trigger and `char` is a configured terminator.
    public func appendCharacter(_ char: Character) -> TriggerMatchResult? {
        if terminatorConfig.isTerminator(char) {
            // Check longest matching suffix trigger first
            let candidateTriggers = triggers.sorted { $0.count > $1.count }
            for trigger in candidateTriggers where !trigger.isEmpty {
                if buffer.hasSuffix(trigger) {
                    // Require word boundary or start of buffer before trigger (or trigger starts with prefix like `;`)
                    let prefixLen = buffer.count - trigger.count
                    let boundaryOK: Bool
                    if prefixLen == 0 {
                        boundaryOK = true
                    } else {
                        let beforeIdx = buffer.index(buffer.startIndex, offsetBy: prefixLen - 1)
                        let beforeChar = buffer[beforeIdx]
                        boundaryOK = beforeChar.isWhitespace || trigger.hasPrefix(";")
                    }
                    if boundaryOK {
                        buffer.removeAll(keepingCapacity: true)
                        // Backspace the trigger characters PLUS the terminator that was just typed
                        return TriggerMatchResult(
                            trigger: trigger,
                            terminator: char,
                            backspaceCount: trigger.count + 1
                        )
                    }
                }
            }
            // No match; keep terminator in rolling buffer so next trigger has boundary context
            appendToRollingBuffer(char)
            return nil
        }

        appendToRollingBuffer(char)
        return nil
    }

    private func appendToRollingBuffer(_ char: Character) {
        buffer.append(char)
        if buffer.count > maxBufferLength {
            buffer.removeFirst(buffer.count - maxBufferLength)
        }
    }
}
