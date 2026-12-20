import SwiftUI
import AppKit
import ClipshelfCore

/// Actions dispatched by the native AppKit right-click NSMenu on every ClipCardView.
public struct ClipCardActions {
    public var onSelect: (Clip) -> Void
    public var onOpen: (Clip) -> Void
    public var onPaste: (Clip, Bool) -> Void // (clip, plainTextOnly)
    public var onCopyOCRText: (Clip) -> Void
    public var onToggleFavorite: (Clip) -> Void
    public var onTogglePin: (Clip) -> Void
    public var onToggleCollection: (Clip, ClipCollection) -> Void
    public var onNewCollectionForClip: (Clip) -> Void
    public var onAssignKeyboardSlot: (Clip, Int?) -> Void
    public var onAddInlineShortcut: (Clip) -> Void
    public var onQuickReminder: (Clip, ClipReminder?) -> Void
    public var onPickReminderDate: (Clip) -> Void
    public var onResizeImage: (Clip, Double) -> Void
    public var onCustomResizeImage: (Clip) -> Void
    public var onConvertImage: (Clip, ImageExportFormat) -> Void
    public var onRemoveBackground: (Clip) -> Void
    public var onDelete: (Clip) -> Void

    public init(
        onSelect: @escaping (Clip) -> Void = { _ in },
        onOpen: @escaping (Clip) -> Void = { _ in },
        onPaste: @escaping (Clip, Bool) -> Void = { _, _ in },
        onCopyOCRText: @escaping (Clip) -> Void = { _ in },
        onToggleFavorite: @escaping (Clip) -> Void = { _ in },
        onTogglePin: @escaping (Clip) -> Void = { _ in },
        onToggleCollection: @escaping (Clip, ClipCollection) -> Void = { _, _ in },
        onNewCollectionForClip: @escaping (Clip) -> Void = { _ in },
        onAssignKeyboardSlot: @escaping (Clip, Int?) -> Void = { _, _ in },
        onAddInlineShortcut: @escaping (Clip) -> Void = { _ in },
        onQuickReminder: @escaping (Clip, ClipReminder?) -> Void = { _, _ in },
        onPickReminderDate: @escaping (Clip) -> Void = { _ in },
        onResizeImage: @escaping (Clip, Double) -> Void = { _, _ in },
        onCustomResizeImage: @escaping (Clip) -> Void = { _ in },
        onConvertImage: @escaping (Clip, ImageExportFormat) -> Void = { _, _ in },
        onRemoveBackground: @escaping (Clip) -> Void = { _ in },
        onDelete: @escaping (Clip) -> Void = { _ in }
    ) {
        self.onSelect = onSelect
        self.onOpen = onOpen
        self.onPaste = onPaste
        self.onCopyOCRText = onCopyOCRText
        self.onToggleFavorite = onToggleFavorite
        self.onTogglePin = onTogglePin
        self.onToggleCollection = onToggleCollection
        self.onNewCollectionForClip = onNewCollectionForClip
        self.onAssignKeyboardSlot = onAssignKeyboardSlot
        self.onAddInlineShortcut = onAddInlineShortcut
        self.onQuickReminder = onQuickReminder
        self.onPickReminderDate = onPickReminderDate
        self.onResizeImage = onResizeImage
        self.onCustomResizeImage = onCustomResizeImage
        self.onConvertImage = onConvertImage
        self.onRemoveBackground = onRemoveBackground
        self.onDelete = onDelete
    }
}

/// Builds a genuine native AppKit NSMenu for clip cards matching Section 4 exactly.
public final class NativeClipMenuBuilder: NSObject {
    private let clip: Clip
    private let collections: [ClipCollection]
    private let actions: ClipCardActions

    public init(clip: Clip, collections: [ClipCollection], actions: ClipCardActions) {
        self.clip = clip
        self.collections = collections
        self.actions = actions
    }

    public func buildMenu() -> NSMenu {
        let menu = NSMenu(title: clip.title)
        menu.autoenablesItems = false

        // Open
        menu.addItem(makeItem("Open", action: #selector(handleOpen)))

        // Copy text (only when OCR text exists)
        if let ocr = clip.ocrText, !ocr.isEmpty {
            menu.addItem(makeItem("Copy text", action: #selector(handleCopyOCR)))
        }

        // Collection submenu
        let colItem = NSMenuItem(title: "Collection", action: nil, keyEquivalent: "")
        let colMenu = NSMenu(title: "Collection")
        for col in collections {
            let item = NSMenuItem(title: col.name, action: #selector(handleToggleCollection(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = col
            item.state = clip.collectionIDs.contains(col.id) ? .on : .off
            colMenu.addItem(item)
        }
        if !collections.isEmpty {
            colMenu.addItem(.separator())
        }
        colMenu.addItem(makeItem("New…", action: #selector(handleNewCollection)))
        colItem.submenu = colMenu
        menu.addItem(colItem)

        // Pin
        let pinItem = makeItem(clip.isPinned ? "Unpin" : "Pin", action: #selector(handlePin))
        menu.addItem(pinItem)

        // Add shortcut (0-9)
        let shortcutItem = NSMenuItem(title: "Add shortcut", action: nil, keyEquivalent: "")
        let shortcutMenu = NSMenu(title: "Add shortcut")
        for slot in 0...9 {
            let item = NSMenuItem(title: "⌃⌘\(slot)", action: #selector(handleAssignSlot(_:)), keyEquivalent: "")
            item.target = self
            item.tag = slot
            item.state = clip.keyboardSlot == slot ? .on : .off
            shortcutMenu.addItem(item)
        }
        if clip.keyboardSlot != nil {
            shortcutMenu.addItem(.separator())
            let clearItem = NSMenuItem(title: "Remove shortcut", action: #selector(handleClearSlot), keyEquivalent: "")
            clearItem.target = self
            shortcutMenu.addItem(clearItem)
        }
        shortcutItem.submenu = shortcutMenu
        menu.addItem(shortcutItem)

        // Add inline shortcut
        let inlineTitle = clip.inlineTrigger.map { "Inline shortcut (\($0))…" } ?? "Add inline shortcut"
        menu.addItem(makeItem(inlineTitle, action: #selector(handleAddInlineShortcut)))

        // Add reminder submenu
        let remItem = NSMenuItem(title: "Add reminder", action: nil, keyEquivalent: "")
        let remMenu = NSMenu(title: "Add reminder")
        remMenu.addItem(makeItem("In 1 hour", action: #selector(handleRemind1Hour)))
        remMenu.addItem(makeItem("Tonight", action: #selector(handleRemindTonight)))
        remMenu.addItem(makeItem("Tomorrow", action: #selector(handleRemindTomorrow)))
        remMenu.addItem(makeItem("Pick date & time…", action: #selector(handlePickReminderDate)))
        if !clip.sourceBundleID.isEmpty {
            remMenu.addItem(.separator())
            remMenu.addItem(makeItem("When I return to \(clip.sourceAppName)", action: #selector(handleRemindOnReturn)))
        }
        if clip.reminder != nil {
            remMenu.addItem(.separator())
            remMenu.addItem(makeItem("Clear reminder", action: #selector(handleClearReminder)))
        }
        remItem.submenu = remMenu
        menu.addItem(remItem)

        // Image-only items
        if clip.kind.isImageLike {
            menu.addItem(.separator())

            let resizeItem = NSMenuItem(title: "Resize", action: nil, keyEquivalent: "")
            let resizeMenu = NSMenu(title: "Resize")
            resizeMenu.addItem(makeItem("50%", action: #selector(handleResize50)))
            resizeMenu.addItem(makeItem("1x", action: #selector(handleResize1x)))
            resizeMenu.addItem(makeItem("2x", action: #selector(handleResize2x)))
            resizeMenu.addItem(.separator())
            resizeMenu.addItem(makeItem("Custom…", action: #selector(handleResizeCustom)))
            resizeItem.submenu = resizeMenu
            menu.addItem(resizeItem)

            let convertItem = NSMenuItem(title: "Convert", action: nil, keyEquivalent: "")
            let convertMenu = NSMenu(title: "Convert")
            for fmt in ImageExportFormat.allCases {
                let item = NSMenuItem(title: fmt.displayName, action: #selector(handleConvert(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = fmt
                convertMenu.addItem(item)
            }
            convertItem.submenu = convertMenu
            menu.addItem(convertItem)

            menu.addItem(makeItem("Remove Background", action: #selector(handleRemoveBackground)))
        }

        menu.addItem(.separator())
        menu.addItem(makeItem("Delete", action: #selector(handleDelete)))
        return menu
    }

    private func makeItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func handleOpen() { actions.onOpen(clip) }
    @objc private func handleCopyOCR() { actions.onCopyOCRText(clip) }
    @objc private func handlePin() { actions.onTogglePin(clip) }
    @objc private func handleNewCollection() { actions.onNewCollectionForClip(clip) }
    @objc private func handleAddInlineShortcut() { actions.onAddInlineShortcut(clip) }
    @objc private func handlePickReminderDate() { actions.onPickReminderDate(clip) }
    @objc private func handleResize50() { actions.onResizeImage(clip, 0.5) }
    @objc private func handleResize1x() { actions.onResizeImage(clip, 1.0) }
    @objc private func handleResize2x() { actions.onResizeImage(clip, 2.0) }
    @objc private func handleResizeCustom() { actions.onCustomResizeImage(clip) }
    @objc private func handleRemoveBackground() { actions.onRemoveBackground(clip) }
    @objc private func handleDelete() { actions.onDelete(clip) }

    @objc private func handleToggleCollection(_ sender: NSMenuItem) {
        if let col = sender.representedObject as? ClipCollection {
            actions.onToggleCollection(clip, col)
        }
    }

    @objc private func handleAssignSlot(_ sender: NSMenuItem) {
        actions.onAssignKeyboardSlot(clip, sender.tag)
    }

    @objc private func handleClearSlot() {
        actions.onAssignKeyboardSlot(clip, nil)
    }

    @objc private func handleRemind1Hour() {
        actions.onQuickReminder(clip, .date(Date().addingTimeInterval(3600)))
    }

    @objc private func handleRemindTonight() {
        let cal = Calendar.current
        var comps = cal.dateComponents([.year, .month, .day], from: Date())
        comps.hour = 20
        comps.minute = 0
        var target = cal.date(from: comps) ?? Date().addingTimeInterval(3600 * 4)
        if target <= Date() {
            target = Date().addingTimeInterval(3600 * 2)
        }
        actions.onQuickReminder(clip, .date(target))
    }

    @objc private func handleRemindTomorrow() {
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: Date()) ?? Date().addingTimeInterval(86400)
        var comps = cal.dateComponents([.year, .month, .day], from: tomorrow)
        comps.hour = 9
        comps.minute = 0
        let target = cal.date(from: comps) ?? tomorrow
        actions.onQuickReminder(clip, .date(target))
    }

    @objc private func handleRemindOnReturn() {
        actions.onQuickReminder(clip, .onReturnToSourceApp(bundleID: clip.sourceBundleID, appName: clip.sourceAppName))
    }

    @objc private func handleClearReminder() {
        actions.onQuickReminder(clip, nil)
    }

    @objc private func handleConvert(_ sender: NSMenuItem) {
        if let fmt = sender.representedObject as? ImageExportFormat {
            actions.onConvertImage(clip, fmt)
        }
    }
}

/// Transparent NSView overlay that intercepts right-clicks and pops up a genuine native AppKit NSMenu
/// without interfering with SwiftUI left-clicks, double-clicks, hover, or drag gestures.
public struct NativeContextMenuOverlay: NSViewRepresentable {
    public let menuProvider: () -> NSMenu

    public init(menuProvider: @escaping () -> NSMenu) {
        self.menuProvider = menuProvider
    }

    public func makeNSView(context: Context) -> RightClickCatcherView {
        let view = RightClickCatcherView()
        view.menuProvider = menuProvider
        return view
    }

    public func updateNSView(_ nsView: RightClickCatcherView, context: Context) {
        nsView.menuProvider = menuProvider
    }

    public final class RightClickCatcherView: NSView {
        var menuProvider: (() -> NSMenu)?
        private var activeBuilder: AnyObject?

        public override func hitTest(_ point: NSPoint) -> NSView? {
            // Only intercept right-click / control-click events so SwiftUI receives all normal clicks & drags
            if let event = NSApp.currentEvent {
                if event.type == .rightMouseDown ||
                    (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) {
                    return self
                }
            }
            return nil
        }

        public override func rightMouseDown(with event: NSEvent) {
            showMenu(with: event)
        }

        public override func mouseDown(with event: NSEvent) {
            if event.modifierFlags.contains(.control) {
                showMenu(with: event)
            } else {
                super.mouseDown(with: event)
            }
        }

        private func showMenu(with event: NSEvent) {
            guard let menu = menuProvider?() else { return }
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        }
    }
}
