import Foundation

// MARK: - RetentionPolicy

public enum RetentionPolicy: String, Codable, CaseIterable, Sendable {
    case sevenDays = "7"
    case fifteenDays = "15"
    case thirtyDays = "30"
    case ninetyDays = "90"
    case forever = "forever"

    public var displayName: String {
        switch self {
        case .sevenDays: return "7 days"
        case .fifteenDays: return "15 days"
        case .thirtyDays: return "30 days"
        case .ninetyDays: return "90 days"
        case .forever: return "Forever"
        }
    }

    public var days: Int? {
        switch self {
        case .sevenDays: return 7
        case .fifteenDays: return 15
        case .thirtyDays: return 30
        case .ninetyDays: return 90
        case .forever: return nil
        }
    }
}

// MARK: - AppearancePreference

public enum AppearancePreference: String, Codable, CaseIterable, Sendable {
    case dark
    case light
    case system

    public var displayName: String {
        rawValue.capitalized
    }
}

// MARK: - InlineTerminatorSet

public struct InlineTerminatorConfig: Codable, Equatable, Sendable {
    public var space: Bool
    public var tab: Bool
    public var returnKey: Bool
    public var punctuation: Bool

    public init(space: Bool = true, tab: Bool = true, returnKey: Bool = true, punctuation: Bool = true) {
        self.space = space
        self.tab = tab
        self.returnKey = returnKey
        self.punctuation = punctuation
    }

    public func isTerminator(_ char: Character) -> Bool {
        if space && char == " " { return true }
        if tab && char == "\t" { return true }
        if returnKey && (char == "\n" || char == "\r") { return true }
        if punctuation && ".,!?:;()[]{}\"'".contains(char) { return true }
        return false
    }
}

// MARK: - HotkeyBinding

public struct HotkeyBinding: Codable, Equatable, Hashable, Sendable {
    public var keyCode: UInt32
    public var modifiers: UInt32 // Carbon modifier flags (cmdKey, controlKey, optionKey, shiftKey)

    public init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

public enum HotkeyAction: String, CaseIterable, Codable, Sendable {
    case quickPaste
    case notchShelf
    case libraryWindow
    case manualCapture
    case multiClipAdd
    case pasteSlot0
    case pasteSlot1
    case pasteSlot2
    case pasteSlot3
    case pasteSlot4
    case pasteSlot5
    case pasteSlot6
    case pasteSlot7
    case pasteSlot8
    case pasteSlot9

    public var displayName: String {
        switch self {
        case .quickPaste: return "Quick Paste Popover"
        case .notchShelf: return "Toggle Notch Shelf"
        case .libraryWindow: return "Open Library Window"
        case .manualCapture: return "Manual Capture"
        case .multiClipAdd: return "Add to Multi-Clip Collector"
        case .pasteSlot0: return "Paste Clip Slot 0"
        case .pasteSlot1: return "Paste Clip Slot 1"
        case .pasteSlot2: return "Paste Clip Slot 2"
        case .pasteSlot3: return "Paste Clip Slot 3"
        case .pasteSlot4: return "Paste Clip Slot 4"
        case .pasteSlot5: return "Paste Clip Slot 5"
        case .pasteSlot6: return "Paste Clip Slot 6"
        case .pasteSlot7: return "Paste Clip Slot 7"
        case .pasteSlot8: return "Paste Clip Slot 8"
        case .pasteSlot9: return "Paste Clip Slot 9"
        }
    }

    public var slotIndex: Int? {
        switch self {
        case .pasteSlot0: return 0
        case .pasteSlot1: return 1
        case .pasteSlot2: return 2
        case .pasteSlot3: return 3
        case .pasteSlot4: return 4
        case .pasteSlot5: return 5
        case .pasteSlot6: return 6
        case .pasteSlot7: return 7
        case .pasteSlot8: return 8
        case .pasteSlot9: return 9
        default: return nil
        }
    }
}

// MARK: - RuleSettings

public struct RuleSettings: Codable, Equatable, Sendable {
    public var ignoredApps: [String] // Bundle IDs
    public var disabledKinds: Set<ClipKind>
    public var sizeLimitMB: Int? // 1...250 or nil (no limit)
    public var sensitiveDetection: Bool
    public var manualCapture: Bool
    public var pausedUntil: Date?
    public var pausedIndefinitely: Bool

    public init(
        ignoredApps: [String] = [],
        disabledKinds: Set<ClipKind> = [],
        sizeLimitMB: Int? = 50,
        sensitiveDetection: Bool = true,
        manualCapture: Bool = false,
        pausedUntil: Date? = nil,
        pausedIndefinitely: Bool = false
    ) {
        self.ignoredApps = ignoredApps
        self.disabledKinds = disabledKinds
        self.sizeLimitMB = sizeLimitMB
        self.sensitiveDetection = sensitiveDetection
        self.manualCapture = manualCapture
        self.pausedUntil = pausedUntil
        self.pausedIndefinitely = pausedIndefinitely
    }

    public func isPaused(now: Date = Date()) -> Bool {
        if pausedIndefinitely { return true }
        if let until = pausedUntil, until > now { return true }
        return false
    }
}

// MARK: - AppSettingsStore

public final class AppSettingsStore: ObservableObject {
    public static let shared = AppSettingsStore()

    private let defaults: UserDefaults

    @Published public var rules: RuleSettings {
        didSet { saveCodable(rules, key: Keys.rules) }
    }
    @Published public var retentionPolicy: RetentionPolicy {
        didSet { defaults.set(retentionPolicy.rawValue, forKey: Keys.retention) }
    }
    @Published public var appearance: AppearancePreference {
        didSet { defaults.set(appearance.rawValue, forKey: Keys.appearance) }
    }
    @Published public var notchHoverEnabled: Bool {
        didSet { defaults.set(notchHoverEnabled, forKey: Keys.notchHoverEnabled) }
    }
    @Published public var notchHoverDelayMs: Int {
        didSet { defaults.set(notchHoverDelayMs, forKey: Keys.notchHoverDelayMs) }
    }
    @Published public var showCopyToast: Bool {
        didSet { defaults.set(showCopyToast, forKey: Keys.showCopyToast) }
    }
    @Published public var showSkippedClipToast: Bool {
        didSet { defaults.set(showSkippedClipToast, forKey: Keys.showSkippedClipToast) }
    }
    @Published public var screenshotWatchEnabled: Bool {
        didSet { defaults.set(screenshotWatchEnabled, forKey: Keys.screenshotWatchEnabled) }
    }
    @Published public var customScreenshotFolder: String? {
        didSet { defaults.set(customScreenshotFolder, forKey: Keys.customScreenshotFolder) }
    }
    @Published public var restorePasteboardAfterPaste: Bool {
        didSet { defaults.set(restorePasteboardAfterPaste, forKey: Keys.restorePasteboard) }
    }
    @Published public var inlineShortcutsEnabled: Bool {
        didSet { defaults.set(inlineShortcutsEnabled, forKey: Keys.inlineShortcutsEnabled) }
    }
    @Published public var inlineTerminators: InlineTerminatorConfig {
        didSet { saveCodable(inlineTerminators, key: Keys.inlineTerminators) }
    }
    @Published public var cloudKitSyncEnabled: Bool {
        didSet { defaults.set(cloudKitSyncEnabled, forKey: Keys.cloudKitSyncEnabled) }
    }
    @Published public var hasCompletedOnboarding: Bool {
        didSet { defaults.set(hasCompletedOnboarding, forKey: Keys.hasCompletedOnboarding) }
    }
    @Published public var hotkeyBindings: [HotkeyAction: HotkeyBinding] {
        didSet { saveCodable(hotkeyBindings, key: Keys.hotkeyBindings) }
    }
    @Published public var userDisplayName: String {
        didSet { defaults.set(userDisplayName, forKey: Keys.userDisplayName) }
    }

    private enum Keys {
        static let rules = "clipshelf.rules"
        static let retention = "clipshelf.retention"
        static let appearance = "clipshelf.appearance"
        static let notchHoverEnabled = "clipshelf.notchHoverEnabled"
        static let notchHoverDelayMs = "clipshelf.notchHoverDelayMs"
        static let showCopyToast = "clipshelf.showCopyToast"
        static let showSkippedClipToast = "clipshelf.showSkippedClipToast"
        static let screenshotWatchEnabled = "clipshelf.screenshotWatchEnabled"
        static let customScreenshotFolder = "clipshelf.customScreenshotFolder"
        static let restorePasteboard = "clipshelf.restorePasteboard"
        static let inlineShortcutsEnabled = "clipshelf.inlineShortcutsEnabled"
        static let inlineTerminators = "clipshelf.inlineTerminators"
        static let cloudKitSyncEnabled = "clipshelf.cloudKitSyncEnabled"
        static let hasCompletedOnboarding = "clipshelf.hasCompletedOnboarding"
        static let hotkeyBindings = "clipshelf.hotkeyBindings"
        static let userDisplayName = "clipshelf.userDisplayName"
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.rules = Self.loadCodable(from: defaults, key: Keys.rules) ?? RuleSettings()
        self.retentionPolicy = RetentionPolicy(rawValue: defaults.string(forKey: Keys.retention) ?? "") ?? .thirtyDays
        self.appearance = AppearancePreference(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .dark
        self.notchHoverEnabled = defaults.object(forKey: Keys.notchHoverEnabled) as? Bool ?? true
        self.notchHoverDelayMs = defaults.object(forKey: Keys.notchHoverDelayMs) as? Int ?? 300
        self.showCopyToast = defaults.object(forKey: Keys.showCopyToast) as? Bool ?? true
        self.showSkippedClipToast = defaults.object(forKey: Keys.showSkippedClipToast) as? Bool ?? false
        self.screenshotWatchEnabled = defaults.object(forKey: Keys.screenshotWatchEnabled) as? Bool ?? true
        self.customScreenshotFolder = defaults.string(forKey: Keys.customScreenshotFolder)
        self.restorePasteboardAfterPaste = defaults.object(forKey: Keys.restorePasteboard) as? Bool ?? false
        self.inlineShortcutsEnabled = defaults.object(forKey: Keys.inlineShortcutsEnabled) as? Bool ?? true
        self.inlineTerminators = Self.loadCodable(from: defaults, key: Keys.inlineTerminators) ?? InlineTerminatorConfig()
        self.cloudKitSyncEnabled = defaults.object(forKey: Keys.cloudKitSyncEnabled) as? Bool ?? false
        self.hasCompletedOnboarding = defaults.object(forKey: Keys.hasCompletedOnboarding) as? Bool ?? false
        self.hotkeyBindings = Self.loadCodable(from: defaults, key: Keys.hotkeyBindings) ?? Self.defaultHotkeyBindings()
        self.userDisplayName = defaults.string(forKey: Keys.userDisplayName) ?? NSFullUserName()
    }

    public static func defaultHotkeyBindings() -> [HotkeyAction: HotkeyBinding] {
        // Carbon modifier constants: cmdKey = 256 (0x100), shiftKey = 512 (0x200), optionKey = 2048 (0x800), controlKey = 4096 (0x1000)
        let cmd: UInt32 = 256
        let shift: UInt32 = 512
        let opt: UInt32 = 2048
        let ctrl: UInt32 = 4096

        return [
            .quickPaste:    HotkeyBinding(keyCode: 9, modifiers: ctrl | cmd),          // ⌃⌘V
            .notchShelf:    HotkeyBinding(keyCode: 9, modifiers: opt | cmd),           // ⌥⌘V
            .libraryWindow: HotkeyBinding(keyCode: 37, modifiers: shift | cmd),        // ⇧⌘L
            .manualCapture: HotkeyBinding(keyCode: 8, modifiers: ctrl | opt | cmd),    // ⌃⌥⌘C
            .multiClipAdd:  HotkeyBinding(keyCode: 46, modifiers: ctrl | opt | cmd),   // ⌃⌥⌘M
            .pasteSlot0:    HotkeyBinding(keyCode: 29, modifiers: ctrl | cmd),         // ⌃⌘0
            .pasteSlot1:    HotkeyBinding(keyCode: 18, modifiers: ctrl | cmd),         // ⌃⌘1
            .pasteSlot2:    HotkeyBinding(keyCode: 19, modifiers: ctrl | cmd),         // ⌃⌘2
            .pasteSlot3:    HotkeyBinding(keyCode: 20, modifiers: ctrl | cmd),         // ⌃⌘3
            .pasteSlot4:    HotkeyBinding(keyCode: 21, modifiers: ctrl | cmd),         // ⌃⌘4
            .pasteSlot5:    HotkeyBinding(keyCode: 23, modifiers: ctrl | cmd),         // ⌃⌘5
            .pasteSlot6:    HotkeyBinding(keyCode: 22, modifiers: ctrl | cmd),         // ⌃⌘6
            .pasteSlot7:    HotkeyBinding(keyCode: 26, modifiers: ctrl | cmd),         // ⌃⌘7
            .pasteSlot8:    HotkeyBinding(keyCode: 28, modifiers: ctrl | cmd),         // ⌃⌘8
            .pasteSlot9:    HotkeyBinding(keyCode: 25, modifiers: ctrl | cmd)          // ⌃⌘9
        ]
    }

    public func resolvedScreenshotFolder() -> URL {
        if let custom = customScreenshotFolder, !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath)
        }
        if let screenCapture = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"),
           !screenCapture.isEmpty {
            return URL(fileURLWithPath: (screenCapture as NSString).expandingTildeInPath)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
    }

    private func saveCodable<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        }
    }

    private static func loadCodable<T: Decodable>(from defaults: UserDefaults, key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}
