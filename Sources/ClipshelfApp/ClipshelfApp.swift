import SwiftUI
import AppKit

public final class ClipshelfAppDelegate: NSObject, NSApplicationDelegate {
    @MainActor public var coordinator: AppCoordinator?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Run as a menu-bar agent by default (no Dock icon unless Library window is open)
        NSApp.setActivationPolicy(.accessory)

        Task { @MainActor in
            let coord = AppCoordinator()
            self.coordinator = coord
            coord.startServices()
        }
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
public struct ClipshelfApp: App {
    @NSApplicationDelegateAdaptor(ClipshelfAppDelegate.self) private var appDelegate

    public init() {}

    public var body: some Scene {
        Settings {
            if let coordinator = appDelegate.coordinator {
                SettingsView(coordinator: coordinator)
            } else {
                Text("Loading Clipshelf Settings…")
                    .frame(width: 480, height: 320)
            }
        }
    }
}
