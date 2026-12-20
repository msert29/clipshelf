import AppKit
import SwiftUI
import ClipshelfCore

/// Native NSStatusItem menu-bar extra matching Section 5.4 exactly.
/// Uses a template icon (filled when capturing, outlined when paused) and a native NSMenu.
@MainActor
public final class StatusBarController: NSObject, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private weak var coordinator: AppCoordinator?

    public func configure(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.statusItem = item
        updateIcon()

        let menu = NSMenu(title: "Clipshelf")
        menu.delegate = self
        item.menu = menu
    }

    public func updateIcon() {
        guard let button = statusItem?.button, let coordinator else { return }
        let isPaused = coordinator.settings.rules.isPaused()
        let symbolName = isPaused ? "rectangle.stack" : "rectangle.stack.fill"
        let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: isPaused ? "Clipshelf (Paused)" : "Clipshelf")
        img?.isTemplate = true
        button.image = img
        button.toolTip = isPaused ? "Clipshelf (Capture Paused)" : "Clipshelf"
    }

    // MARK: - NSMenuDelegate (rebuilds dynamically before opening)

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let coordinator else { return }
        updateIcon()

        // Open Library Window ⇧⌘L
        let libItem = makeItem("Open Library Window", action: #selector(openLibrary), key: "l", mods: [.shift, .command])
        menu.addItem(libItem)

        // Quick Paste… ⌃⌘V
        let qpItem = makeItem("Quick Paste…", action: #selector(openQuickPaste), key: "v", mods: [.control, .command])
        menu.addItem(qpItem)

        // Notch Shelf toggle ⌥⌘V
        let shelfItem = makeItem("Toggle Notch Shelf", action: #selector(toggleNotchShelf), key: "v", mods: [.option, .command])
        menu.addItem(shelfItem)

        // History ▸ (last 10: app icon + truncated title or size, shortcut ^⌘0...^⌘9)
        let historyParent = NSMenuItem(title: "History", action: nil, keyEquivalent: "")
        let historyMenu = NSMenu(title: "History")
        let slots = (try? coordinator.database.fetchRecentForSlots(limit: 10)) ?? [:]
        if slots.isEmpty {
            let empty = NSMenuItem(title: "No clips yet", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            historyMenu.addItem(empty)
        } else {
            for slot in 0...9 {
                guard let clip = slots[slot] else { continue }
                let label = clip.title.isEmpty ? clip.formattedByteSize : String(clip.title.prefix(38))
                let item = NSMenuItem(title: label, action: #selector(pasteHistorySlot(_:)), keyEquivalent: "\(slot)")
                item.keyEquivalentModifierMask = [.control, .command]
                item.target = self
                item.tag = slot
                let icon = AppIconCache.shared.icon(for: clip.sourceBundleID)
                let smallIcon = (icon.copy() as? NSImage) ?? icon
                smallIcon.size = NSSize(width: 16, height: 16)
                item.image = smallIcon
                historyMenu.addItem(item)
            }
        }
        historyParent.submenu = historyMenu
        menu.addItem(historyParent)

        menu.addItem(.separator())

        // Settings ▸
        let settingsParent = NSMenuItem(title: "Settings", action: nil, keyEquivalent: "")
        let settingsMenu = NSMenu(title: "Settings")
        settingsMenu.addItem(makeItem("Open Settings…", action: #selector(openSettings), key: ",", mods: [.command]))
        settingsMenu.addItem(makeItem("Toggle Notch Hover", action: #selector(toggleNotchHover), state: coordinator.settings.notchHoverEnabled))
        settingsMenu.addItem(makeItem("Show Copy Toast", action: #selector(toggleCopyToast), state: coordinator.settings.showCopyToast))
        settingsParent.submenu = settingsMenu
        menu.addItem(settingsParent)

        // Privacy ▸
        let privacyParent = NSMenuItem(title: "Privacy", action: nil, keyEquivalent: "")
        let privacyMenu = NSMenu(title: "Privacy")
        privacyMenu.addItem(makeItem("Sensitive Detection", action: #selector(toggleSensitiveDetection), state: coordinator.settings.rules.sensitiveDetection))
        privacyMenu.addItem(makeItem("Ignored Apps…", action: #selector(openSettings)))
        privacyMenu.addItem(makeItem("Manual Capture Mode", action: #selector(toggleManualCapture), state: coordinator.settings.rules.manualCapture))
        privacyParent.submenu = privacyMenu
        menu.addItem(privacyParent)

        // Pause ▸
        let isPaused = coordinator.settings.rules.isPaused()
        let pauseParent = NSMenuItem(title: isPaused ? "Paused" : "Pause", action: nil, keyEquivalent: "")
        let pauseMenu = NSMenu(title: "Pause")
        if isPaused {
            pauseMenu.addItem(makeItem("Resume Capture", action: #selector(resumeCapture)))
            pauseMenu.addItem(.separator())
        }
        pauseMenu.addItem(makeItem("15 minutes", action: #selector(pause15Min)))
        pauseMenu.addItem(makeItem("1 hour", action: #selector(pause1Hour)))
        pauseMenu.addItem(makeItem("Until tomorrow", action: #selector(pauseUntilTomorrow)))
        pauseMenu.addItem(makeItem("Indefinitely", action: #selector(pauseIndefinitely)))
        pauseParent.submenu = pauseMenu
        menu.addItem(pauseParent)

        menu.addItem(.separator())

        // Clear History ▸
        let clearParent = NSMenuItem(title: "Clear History", action: nil, keyEquivalent: "")
        let clearMenu = NSMenu(title: "Clear History")
        clearMenu.addItem(makeItem("Last hour", action: #selector(clearLastHour)))
        clearMenu.addItem(makeItem("Today", action: #selector(clearToday)))
        clearMenu.addItem(makeItem("All non-favorites", action: #selector(clearNonFavorites)))
        clearMenu.addItem(.separator())
        clearMenu.addItem(makeItem("Everything…", action: #selector(clearEverything)))
        clearParent.submenu = clearMenu
        menu.addItem(clearParent)

        // Help ▸
        let helpParent = NSMenuItem(title: "Help", action: nil, keyEquivalent: "")
        let helpMenu = NSMenu(title: "Help")
        helpMenu.addItem(makeItem("Welcome & Permissions…", action: #selector(openOnboarding)))
        helpMenu.addItem(makeItem("Reveal Data Folder in Finder", action: #selector(revealDataFolder)))
        helpParent.submenu = helpMenu
        menu.addItem(helpParent)

        menu.addItem(.separator())

        // Quit ⌘Q
        menu.addItem(makeItem("Quit Clipshelf", action: #selector(quitApp), key: "q", mods: [.command]))
    }

    private func makeItem(
        _ title: String,
        action: Selector,
        key: String = "",
        mods: NSEvent.ModifierFlags = [],
        state: Bool? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = mods
        item.target = self
        if let state {
            item.state = state ? .on : .off
        }
        return item
    }

    // MARK: - Menu Actions

    @objc private func openLibrary() { coordinator?.openLibraryWindow() }
    @objc private func openQuickPaste() { coordinator?.quickPasteController.openAtCaret() }
    @objc private func toggleNotchShelf() { coordinator?.notchController.toggleExpanded() }
    @objc private func openSettings() { coordinator?.openSettingsWindow() }
    @objc private func openOnboarding() { coordinator?.openOnboardingWindow() }

    @objc private func pasteHistorySlot(_ sender: NSMenuItem) {
        coordinator?.pasteSlotDirectly(sender.tag)
    }

    @objc private func toggleNotchHover() {
        coordinator?.settings.notchHoverEnabled.toggle()
    }

    @objc private func toggleCopyToast() {
        coordinator?.settings.showCopyToast.toggle()
    }

    @objc private func toggleSensitiveDetection() {
        coordinator?.settings.rules.sensitiveDetection.toggle()
    }

    @objc private func toggleManualCapture() {
        coordinator?.settings.rules.manualCapture.toggle()
    }

    @objc private func resumeCapture() {
        coordinator?.settings.rules.pausedIndefinitely = false
        coordinator?.settings.rules.pausedUntil = nil
        updateIcon()
    }

    @objc private func pause15Min() {
        coordinator?.settings.rules.pausedIndefinitely = false
        coordinator?.settings.rules.pausedUntil = Date().addingTimeInterval(15 * 60)
        updateIcon()
    }

    @objc private func pause1Hour() {
        coordinator?.settings.rules.pausedIndefinitely = false
        coordinator?.settings.rules.pausedUntil = Date().addingTimeInterval(3600)
        updateIcon()
    }

    @objc private func pauseUntilTomorrow() {
        let tomorrow = Calendar.current.startOfDay(for: Date().addingTimeInterval(86400))
        coordinator?.settings.rules.pausedIndefinitely = false
        coordinator?.settings.rules.pausedUntil = tomorrow
        updateIcon()
    }

    @objc private func pauseIndefinitely() {
        coordinator?.settings.rules.pausedIndefinitely = true
        coordinator?.settings.rules.pausedUntil = nil
        updateIcon()
    }

    @objc private func clearLastHour() { confirmAndClear(.lastHour, label: "clips from the last hour") }
    @objc private func clearToday() { confirmAndClear(.today, label: "all clips from today") }
    @objc private func clearNonFavorites() { confirmAndClear(.allNonFavorites, label: "all non-favorite clips") }
    @objc private func clearEverything() { confirmAndClear(.everything, label: "every clip in your Clipshelf history") }

    private func confirmAndClear(_ scope: ClearHistoryScope, label: String) {
        let alert = NSAlert()
        alert.messageText = "Clear Clipboard History?"
        alert.informativeText = "This will permanently remove \(label). This action cannot be undone."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Clear")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            coordinator?.clearHistory(scope: scope)
        }
    }

    @objc private func revealDataFolder() {
        if let dir = coordinator?.database.blobStore.baseDirectory {
            NSWorkspace.shared.activateFileViewerSelecting([dir])
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
