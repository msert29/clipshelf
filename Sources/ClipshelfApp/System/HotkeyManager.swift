import Foundation
import Carbon
import AppKit
import ClipshelfCore

/// Global hotkey manager backed by Carbon's RegisterEventHotKey.
/// Supports rebinding every action in Settings without requiring Accessibility permission.
public final class HotkeyManager {
    public var onAction: ((HotkeyAction) -> Void)?

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    private var actionByID: [UInt32: HotkeyAction] = [:]
    private let signature: OSType = 0x434C5348 // 'CLSH'

    public init() {
        installHandler()
    }

    deinit {
        unregisterAll()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
        }
    }

    private func installHandler() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let callback: EventHandlerUPP = { _, event, userData in
            guard let event, let userData else { return noErr }
            let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            if status == noErr, let action = manager.actionByID[hotKeyID.id] {
                DispatchQueue.main.async {
                    manager.onAction?(action)
                }
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )
    }

    public func register(bindings: [HotkeyAction: HotkeyBinding]) {
        unregisterAll()
        var nextID: UInt32 = 1
        for action in HotkeyAction.allCases {
            guard let binding = bindings[action] else { continue }
            var ref: EventHotKeyRef?
            let hkID = EventHotKeyID(signature: signature, id: nextID)
            let status = RegisterEventHotKey(
                binding.keyCode,
                binding.modifiers,
                hkID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                hotKeyRefs[nextID] = ref
                actionByID[nextID] = action
            }
            nextID += 1
        }
    }

    public func unregisterAll() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        actionByID.removeAll()
    }

    public static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var mods: UInt32 = 0
        if flags.contains(.command) { mods |= UInt32(cmdKey) }
        if flags.contains(.shift)   { mods |= UInt32(shiftKey) }
        if flags.contains(.option)  { mods |= UInt32(optionKey) }
        if flags.contains(.control) { mods |= UInt32(controlKey) }
        return mods
    }

    public static func displayString(for binding: HotkeyBinding) -> String {
        var str = ""
        if (binding.modifiers & UInt32(controlKey)) != 0 { str += "⌃" }
        if (binding.modifiers & UInt32(optionKey)) != 0  { str += "⌥" }
        if (binding.modifiers & UInt32(shiftKey)) != 0   { str += "⇧" }
        if (binding.modifiers & UInt32(cmdKey)) != 0     { str += "⌘" }
        str += keyName(for: binding.keyCode)
        return str
    }

    public static func keyName(for keyCode: UInt32) -> String {
        let map: [UInt32: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
            11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
            18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7",
            27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P",
            36: "↩", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/",
            45: "N", 46: "M", 47: ".", 48: "⇥", 49: "Space", 50: "`", 51: "⌫", 53: "⎋"
        ]
        return map[keyCode] ?? "Key\(keyCode)"
    }
}
