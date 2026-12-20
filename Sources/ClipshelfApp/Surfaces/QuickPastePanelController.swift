import SwiftUI
import AppKit
import ClipshelfCore

/// Floating Quick Paste popover panel (⌃⌘V) positioned at the focused text caret
/// via Accessibility (`CaretPositionResolver`), ~500×420 pt.
@MainActor
public final class QuickPastePanelController: ObservableObject {
    @Published public var isVisible: Bool = false

    private var panel: KeyableNonActivatingPanel?
    private var clickOutsideMonitor: Any?
    private weak var coordinator: AppCoordinator?

    public static let popoverSize = CGSize(width: 500, height: 420)

    public init() {}

    public func configure(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        let panel = KeyableNonActivatingPanel(
            contentRect: NSRect(origin: .zero, size: Self.popoverSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false

        let rootView = QuickPasteView(controller: self, coordinator: coordinator)
        let hosting = NSHostingView(rootView: rootView)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hosting

        panel.onKeyDownEvent = { [weak self] event in
            self?.handleKeyDown(event) ?? false
        }

        self.panel = panel
    }

    public func toggle() {
        if isVisible {
            close()
        } else {
            openAtCaret()
        }
    }

    public func openAtCaret() {
        guard let coordinator, let panel else { return }
        coordinator.notchController.collapse()
        coordinator.capturePreviousFrontmostApp()
        coordinator.quickPasteSearchQuery = ""
        coordinator.quickPasteFilterChip = .all
        coordinator.refreshQuickPasteClips()

        let origin = CaretPositionResolver.bestPopoverOrigin(forPopoverSize: Self.popoverSize)
        panel.setFrame(NSRect(origin: origin, size: Self.popoverSize), display: true)

        isVisible = true
        panel.orderFrontRegardless()
        panel.makeKey()
        installClickOutsideMonitor()
    }

    public func close() {
        removeClickOutsideMonitor()
        isVisible = false
        panel?.orderOut(nil)
    }

    private func installClickOutsideMonitor() {
        removeClickOutsideMonitor()
        clickOutsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isVisible else { return }
                if let frame = self.panel?.frame, !frame.contains(NSEvent.mouseLocation) {
                    self.close()
                }
            }
        }
    }

    private func removeClickOutsideMonitor() {
        if let monitor = clickOutsideMonitor {
            NSEvent.removeMonitor(monitor)
            clickOutsideMonitor = nil
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        guard let coordinator else { return false }
        let code = event.keyCode
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if code == 53 { // Escape
            close()
            return true
        }
        if code == 123 { // Left
            coordinator.moveQuickPasteSelection(by: -1)
            return true
        }
        if code == 124 { // Right
            coordinator.moveQuickPasteSelection(by: 1)
            return true
        }
        if code == 125 { // Down (3 columns)
            coordinator.moveQuickPasteSelection(by: 3)
            return true
        }
        if code == 126 { // Up (3 columns)
            coordinator.moveQuickPasteSelection(by: -3)
            return true
        }
        if code == 36 || code == 76 { // Return / Shift+Return
            if let clip = coordinator.selectedQuickPasteClip {
                let plainOnly = mods.contains(.shift)
                close()
                coordinator.pasteClipIntoPreviousApp(clip, plainTextOnly: plainOnly)
                return true
            }
        }
        return false
    }
}
