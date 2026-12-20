import AppKit
import SwiftUI

/// Caches 14-32 pt source-application icons keyed by bundle identifier to keep strip scrolling at 120 fps.
public final class AppIconCache {
    public static let shared = AppIconCache()
    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 200
    }

    public func icon(for bundleID: String) -> NSImage {
        let key = (bundleID.isEmpty ? "__default__" : bundleID) as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }

        let icon: NSImage
        if !bundleID.isEmpty, let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            icon = NSWorkspace.shared.icon(forFile: appURL.path)
        } else if bundleID == "com.apple.screencaptureui" {
            icon = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Screenshot")
                ?? NSWorkspace.shared.icon(for: .image)
        } else {
            icon = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: "App")
                ?? NSWorkspace.shared.icon(for: .application)
        }

        icon.size = NSSize(width: 28, height: 28)
        cache.setObject(icon, forKey: key)
        return icon
    }
}
