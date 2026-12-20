import AppKit
import ApplicationServices

/// Resolves the on-screen rect of the focused text caret via macOS Accessibility API
/// (`kAXBoundsForRangeParameterizedAttribute`) and falls back to the mouse cursor position.
public enum CaretPositionResolver {
    public static func bestPopoverOrigin(forPopoverSize size: CGSize) -> NSPoint {
        let anchorPoint: NSPoint
        if let caretRect = focusedCaretRectInCocoaCoordinates() {
            // Place popover just below the caret line
            anchorPoint = NSPoint(x: caretRect.minX, y: caretRect.minY - 8)
        } else {
            let mouse = NSEvent.mouseLocation
            anchorPoint = NSPoint(x: mouse.x - size.width / 2, y: mouse.y - 12)
        }

        // Clamp within the visible frame of the screen containing the anchor
        let screen = NSScreen.screens.first(where: { $0.frame.contains(anchorPoint) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        guard let visible = screen?.visibleFrame else {
            return NSPoint(x: anchorPoint.x, y: anchorPoint.y - size.height)
        }

        var originX = anchorPoint.x
        var originY = anchorPoint.y - size.height

        // If placing below caret clips off bottom, flip above caret
        if originY < visible.minY + 12 {
            originY = min(anchorPoint.y + 28, visible.maxY - size.height - 12)
        }

        originX = max(visible.minX + 12, min(originX, visible.maxX - size.width - 12))
        originY = max(visible.minY + 12, min(originY, visible.maxY - size.height - 12))
        return NSPoint(x: originX, y: originY)
    }

    public static func focusedCaretRectInCocoaCoordinates() -> CGRect? {
        guard AXIsProcessTrusted() else { return nil }

        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        let focusErr = AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef)
        guard focusErr == .success, let focusedObj = focusedRef else { return nil }
        let focusedElement = focusedObj as! AXUIElement

        var rangeRef: CFTypeRef?
        let rangeErr = AXUIElementCopyAttributeValue(focusedElement, kAXSelectedTextRangeAttribute as CFString, &rangeRef)
        guard rangeErr == .success, let rangeVal = rangeRef else { return nil }

        var boundsRef: CFTypeRef?
        let boundsErr = AXUIElementCopyParameterizedAttributeValue(
            focusedElement,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            rangeVal,
            &boundsRef
        )
        guard boundsErr == .success, let boundsVal = boundsRef else { return nil }

        var axRect = CGRect.zero
        guard AXValueGetType(boundsVal as! AXValue) == .cgRect,
              AXValueGetValue(boundsVal as! AXValue, .cgRect, &axRect) else {
            return nil
        }

        // Convert AX coordinates (origin at top-left of primary display) to Cocoa screen coordinates (origin bottom-left)
        guard let primaryHeight = NSScreen.screens.first?.frame.height else { return nil }
        let cocoaY = primaryHeight - axRect.origin.y - axRect.height
        return CGRect(x: axRect.origin.x, y: cocoaY, width: axRect.width, height: axRect.height)
    }
}
