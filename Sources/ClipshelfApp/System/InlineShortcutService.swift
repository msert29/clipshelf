import Foundation
import AppKit
import Carbon
import ClipshelfCore

/// Listen-only CGEventTap that monitors typed characters for registered inline triggers (`;welcome`),
/// respects IsSecureEventInputEnabled() so password fields are never touched, and clears its rolling
/// 32-character buffer on clicks, app switches, and navigation keys.
public final class InlineShortcutService {
    public var onTriggerMatched: ((Clip, TriggerMatchResult) -> Void)?

    private let database: ClipDatabase
    private let settings: AppSettingsStore
    private let matcher = InlineTriggerMatcher()
    private var triggerClips: [String: Clip] = [:]

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var appSwitchObserver: NSObjectProtocol?
    private var isExpanding = false

    // Navigation & control key codes that reset the rolling buffer
    private let navigationKeyCodes: Set<Int64> = [
        53, // Escape
        123, 124, 125, 126, // Arrows
        115, 119, 116, 121, // Home, End, PageUp, PageDown
        117 // Forward delete
    ]

    public init(database: ClipDatabase, settings: AppSettingsStore) {
        self.database = database
        self.settings = settings
        reloadTriggers()
        observeAppSwitches()
    }

    deinit {
        stop()
        if let appSwitchObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appSwitchObserver)
        }
    }

    public func reloadTriggers() {
        let map = (try? database.fetchInlineTriggerMap()) ?? [:]
        self.triggerClips = map
        self.matcher.triggers = Set(map.keys)
        self.matcher.terminatorConfig = settings.inlineTerminators
    }

    @discardableResult
    public func start() -> Bool {
        guard settings.inlineShortcutsEnabled else { return false }
        guard AXIsProcessTrusted() else { return false }
        guard eventTap == nil else { return true }

        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.rightMouseDown.rawValue)

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let service = Unmanaged<InlineShortcutService>.fromOpaque(userInfo).takeUnretainedValue()
            service.handleEvent(type: type, event: event)
            return Unmanaged.passUnretained(event)
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: selfPtr
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.eventTap = tap
        self.runLoopSource = source
        return true
    }

    public func stop() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
        matcher.reset()
    }

    public func markExpanding(_ active: Bool) {
        isExpanding = active
        if active {
            matcher.reset()
        }
    }

    private func observeAppSwitches() {
        appSwitchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.matcher.reset()
        }
    }

    private func handleEvent(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return
        }

        guard settings.inlineShortcutsEnabled, !isExpanding else { return }

        // Never inspect or expand in password / secure-input fields
        if IsSecureEventInputEnabled() {
            matcher.reset()
            return
        }

        if type == .leftMouseDown || type == .rightMouseDown {
            matcher.reset()
            return
        }

        guard type == .keyDown else { return }

        // Ignore shortcut combos with Command / Control
        let flags = event.flags
        if flags.contains(.maskCommand) || flags.contains(.maskControl) {
            matcher.reset()
            return
        }

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        if keyCode == 51 { // Backspace
            matcher.handleBackspace()
            return
        }
        if navigationKeyCodes.contains(keyCode) {
            matcher.reset()
            return
        }

        // Extract Unicode character from CGEvent
        var length: Int = 0
        var chars = [UniChar](repeating: 0, count: 4)
        event.keyboardGetUnicodeString(maxStringLength: 4, actualStringLength: &length, unicodeString: &chars)
        guard length > 0 else { return }

        let str = String(utf16CodeUnits: chars, count: length)
        matcher.terminatorConfig = settings.inlineTerminators

        for ch in str {
            if let match = matcher.appendCharacter(ch),
               let clip = triggerClips[match.trigger] {
                isExpanding = true
                DispatchQueue.main.async { [weak self] in
                    self?.onTriggerMatched?(clip, match)
                    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(350)) {
                        self?.isExpanding = false
                    }
                }
                break
            }
        }
    }
}
