import SwiftUI
import AppKit

/// Manages the standard Library macOS window (min 900×600, remembers frame)
/// and toggles the app's Dock activation policy between `.accessory` and `.regular`.
@MainActor
public final class LibraryWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private weak var coordinator: AppCoordinator?

    public func configure(coordinator: AppCoordinator) {
        self.coordinator = coordinator
    }

    public func showWindow(selecting clipID: UUID? = nil) {
        guard let coordinator else { return }
        coordinator.refreshLibraryClips()
        if let clipID {
            coordinator.openedReadingClipID = clipID
        }

        if window == nil {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1080, height: 700),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            win.title = "Clipshelf Library"
            win.titleVisibility = .hidden
            win.toolbarStyle = .unified
            win.minSize = NSSize(width: 900, height: 600)
            win.isReleasedWhenClosed = false
            win.setFrameAutosaveName("ClipshelfLibraryWindowFrame")
            if !win.setFrameUsingName("ClipshelfLibraryWindowFrame") {
                win.center()
            }
            win.delegate = self
            win.contentView = NSHostingView(rootView: LibraryView(coordinator: coordinator))
            self.window = win
        }

        // Toggle activation policy to `.regular` so Library appears in Dock and Cmd+Tab while open
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func closeWindow() {
        window?.close()
    }

    public var isVisible: Bool {
        window?.isVisible ?? false
    }

    public func windowWillClose(_ notification: Notification) {
        // Return to menu-bar agent mode (`.accessory`) when Library closes
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(80)) {
            let hasVisibleStandardWindow = NSApp.windows.contains { win in
                win.isVisible &&
                win.styleMask.contains(.titled) &&
                !(win is NSPanel)
            }
            if !hasVisibleStandardWindow {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }
}
