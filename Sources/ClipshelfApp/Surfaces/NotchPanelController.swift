import SwiftUI
import AppKit
import ClipshelfCore

// MARK: - NotchShape (concave top "ears" + 24 pt bottom corners)

public struct NotchShape: Shape {
    public var earRadius: CGFloat
    public var bottomRadius: CGFloat

    public init(earRadius: CGFloat = 10, bottomRadius: CGFloat = 24) {
        self.earRadius = earRadius
        self.bottomRadius = bottomRadius
    }

    public var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(earRadius, bottomRadius) }
        set {
            earRadius = newValue.first
            bottomRadius = newValue.second
        }
    }

    public func path(in rect: CGRect) -> Path {
        let ear = min(earRadius, rect.width / 8, rect.height / 4)
        let br = min(bottomRadius, (rect.width - ear * 2) / 2, rect.height / 2)

        var path = Path()
        // Start at top-left outer ear tip (flush with screen top)
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        // Top straight edge across full width (flush with top bezel)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        // Top-right concave outward ear curving inward to body right edge
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - ear, y: rect.minY + ear),
            control: CGPoint(x: rect.maxX - ear, y: rect.minY)
        )
        // Right side down to bottom-right corner
        path.addLine(to: CGPoint(x: rect.maxX - ear, y: rect.maxY - br))
        // Bottom-right rounded corner
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - ear - br, y: rect.maxY),
            control: CGPoint(x: rect.maxX - ear, y: rect.maxY)
        )
        // Bottom edge
        path.addLine(to: CGPoint(x: rect.minX + ear + br, y: rect.maxY))
        // Bottom-left rounded corner
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + ear, y: rect.maxY - br),
            control: CGPoint(x: rect.minX + ear, y: rect.maxY)
        )
        // Left side up to top-left concave ear
        path.addLine(to: CGPoint(x: rect.minX + ear, y: rect.minY + ear))
        // Top-left concave outward ear back to origin
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.minY),
            control: CGPoint(x: rect.minX + ear, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}

// MARK: - Non-Activating Key-Capable Panel

public final class KeyableNonActivatingPanel: NSPanel {
    public var onKeyDownEvent: ((NSEvent) -> Bool)?

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    public override func keyDown(with event: NSEvent) {
        if let handler = onKeyDownEvent, handler(event) {
            return
        }
        super.keyDown(with: event)
    }

    public override func cancelOperation(_ sender: Any?) {
        if let handler = onKeyDownEvent {
            // Synthesize Esc handling
            let esc = NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: windowNumber,
                context: nil,
                characters: "\u{1B}",
                charactersIgnoringModifiers: "\u{1B}",
                isARepeat: false,
                keyCode: 53
            )
            if let esc, handler(esc) { return }
        }
        super.cancelOperation(sender)
    }
}

// MARK: - Notch Mode & Toast Models

public enum NotchDisplayMode: Equatable {
    case collapsed
    case toast(NotchToastPayload)
    case expanded
}

public enum NotchToastPayload: Equatable {
    case copied(Clip)
    case skipped(String)
    case pasted(String)
    case info(String)

    public var id: String {
        switch self {
        case .copied(let c): return "copied-\(c.id.uuidString)-\(c.lastCopiedAt.timeIntervalSince1970)"
        case .skipped(let msg): return "skipped-\(msg)"
        case .pasted(let msg): return "pasted-\(msg)"
        case .info(let msg): return "info-\(msg)"
        }
    }
}

public enum NotchInlineSheet: Equatable {
    case quickNote
    case addInlineShortcut(Clip)
    case pickReminderDate(Clip)
    case multiClipCollector
    case newCollection(assignToClip: Clip?)
    case customResize(Clip)
    case templateVariables(clip: Clip, variables: [String], triggerBackspaceCount: Int?, terminator: String?)

    public static func == (lhs: NotchInlineSheet, rhs: NotchInlineSheet) -> Bool {
        switch (lhs, rhs) {
        case (.quickNote, .quickNote): return true
        case (.addInlineShortcut(let a), .addInlineShortcut(let b)): return a.id == b.id
        case (.pickReminderDate(let a), .pickReminderDate(let b)): return a.id == b.id
        case (.multiClipCollector, .multiClipCollector): return true
        case (.newCollection(let a), .newCollection(let b)): return a?.id == b?.id
        case (.customResize(let a), .customResize(let b)): return a.id == b.id
        case (.templateVariables(let a, let av, _, _), .templateVariables(let b, let bv, _, _)):
            return a.id == b.id && av == bv
        default: return false
        }
    }
}

// MARK: - NotchPanelController

@MainActor
public final class NotchPanelController: ObservableObject {
    @Published public var mode: NotchDisplayMode = .collapsed
    @Published public var isDetailPaneVisible: Bool = false
    @Published public var activeInlineSheet: NotchInlineSheet?
    @Published public var isToastHovered: Bool = false
    @Published public var isShelfHovered: Bool = false
    @Published public var isPopoverActive: Bool = false

    private var panel: KeyableNonActivatingPanel?
    private var globalMouseMoveMonitor: Any?
    private var localMouseMoveMonitor: Any?
    private var globalClickMonitor: Any?
    private var hoverOpenWorkItem: DispatchWorkItem?
    private var hoverCloseWorkItem: DispatchWorkItem?
    private var toastDismissWorkItem: DispatchWorkItem?
    private var lastHoveredScreen: NSScreen?

    private weak var coordinator: AppCoordinator?

    public static let expandedWidth: CGFloat = 780 // 760 body + 10+10 ears
    public static let expandedHeight: CGFloat = 304
    public static let detailPaneHeight: CGFloat = 356
    public static let detailGap: CGFloat = 16
    public static let toastWidth: CGFloat = 480
    public static let toastHeight: CGFloat = 54

    public init() {}

    public func configure(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        setupPanel(coordinator: coordinator)
        startHoverMonitoring()
    }

    private func setupPanel(coordinator: AppCoordinator) {
        let initialRect = NSRect(x: 0, y: 0, width: Self.expandedWidth, height: Self.expandedHeight)
        let panel = KeyableNonActivatingPanel(
            contentRect: initialRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true
        panel.ignoresMouseEvents = false

        let rootView = NotchShelfContainerView(controller: self, coordinator: coordinator)
        let hosting = NSHostingView(rootView: rootView)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hosting

        panel.onKeyDownEvent = { [weak self] event in
            self?.handlePanelKeyDown(event) ?? false
        }

        self.panel = panel
    }

    // MARK: - Show / Collapse / Toast

    public func toggleExpanded() {
        if case .expanded = mode {
            collapse()
        } else {
            expand()
        }
    }

    public func expand(selecting clip: Clip? = nil, openDetail: Bool = false) {
        guard let coordinator, let panel else { return }
        hoverOpenWorkItem?.cancel()
        hoverCloseWorkItem?.cancel()
        toastDismissWorkItem?.cancel()

        // Capture previous app only if we're transitioning from non-expanded
        if case .expanded = mode {
            // already open
        } else {
            coordinator.capturePreviousFrontmostApp()
            coordinator.refreshShelfClips()
        }

        if let clip {
            coordinator.selectedShelfClipID = clip.id
            if openDetail {
                isDetailPaneVisible = true
            }
        }

        let targetScreen = screenForCursor()
        lastHoveredScreen = targetScreen
        mode = .expanded
        updatePanelFrame(on: targetScreen)

        panel.orderFrontRegardless()
        panel.makeKey()
        installClickOutsideMonitor()
    }

    public func showInlineSheet(_ sheet: NotchInlineSheet) {
        activeInlineSheet = sheet
        isDetailPaneVisible = false
        expand()
    }

    public func dismissInlineSheet() {
        activeInlineSheet = nil
        if let screen = lastHoveredScreen ?? screenForCursor() {
            updatePanelFrame(on: screen)
        }
    }

    public func toggleDetailPane() {
        guard case .expanded = mode, activeInlineSheet == nil else { return }
        guard coordinator?.selectedShelfClip != nil else { return }
        isDetailPaneVisible.toggle()
        if let screen = lastHoveredScreen ?? screenForCursor() {
            updatePanelFrame(on: screen)
        }
    }

    public func showToast(_ payload: NotchToastPayload, duration: TimeInterval = 1.5) {
        // Don't clobber an actively open expanded shelf
        if case .expanded = mode { return }
        guard let panel else { return }

        toastDismissWorkItem?.cancel()
        isToastHovered = false
        mode = .toast(payload)

        let screen = screenForCursor()
        lastHoveredScreen = screen
        updatePanelFrame(on: screen)
        panel.orderFrontRegardless()

        scheduleToastDismiss(after: duration)
    }

    public func setToastHovered(_ hovered: Bool) {
        isToastHovered = hovered
        if hovered {
            toastDismissWorkItem?.cancel()
        } else if case .toast = mode {
            scheduleToastDismiss(after: 0.7)
        }
    }

    public func setShelfHovered(_ hovered: Bool) {
        isShelfHovered = hovered
        if hovered {
            hoverCloseWorkItem?.cancel()
        } else if case .expanded = mode, activeInlineSheet == nil, !isPopoverActive {
            scheduleHoverClose()
        }
    }

    private func scheduleToastDismiss(after delay: TimeInterval) {
        toastDismissWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.isToastHovered else { return }
            if case .toast = self.mode {
                self.collapse()
            }
        }
        toastDismissWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func scheduleHoverClose() {
        hoverCloseWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard !self.isShelfHovered, self.activeInlineSheet == nil, !self.isPopoverActive else { return }
            if case .expanded = self.mode {
                // Double-check cursor is genuinely outside panel frame
                if let frame = self.panel?.frame, !frame.insetBy(dx: -8, dy: -8).contains(NSEvent.mouseLocation) {
                    self.collapse()
                }
            }
        }
        hoverCloseWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(400), execute: item)
    }

    public func collapse() {
        hoverOpenWorkItem?.cancel()
        hoverCloseWorkItem?.cancel()
        toastDismissWorkItem?.cancel()
        removeClickOutsideMonitor()

        mode = .collapsed
        isDetailPaneVisible = false
        activeInlineSheet = nil
        isShelfHovered = false
        isToastHovered = false
        isPopoverActive = false
        panel?.orderOut(nil)
    }

    public func updatePanelFrame(on screen: NSScreen?) {
        guard let panel, let screen = screen ?? NSScreen.main ?? NSScreen.screens.first else { return }

        let targetWidth: CGFloat
        let targetHeight: CGFloat
        switch mode {
        case .collapsed:
            targetWidth = 220
            targetHeight = 36
        case .toast:
            targetWidth = Self.toastWidth
            targetHeight = Self.toastHeight
        case .expanded:
            targetWidth = Self.expandedWidth
            if isDetailPaneVisible && activeInlineSheet == nil {
                targetHeight = Self.expandedHeight + Self.detailGap + Self.detailPaneHeight
            } else {
                targetHeight = Self.expandedHeight
            }
        }

        let x = screen.frame.midX - (targetWidth / 2)
        let y = screen.frame.maxY - targetHeight
        let newFrame = NSRect(x: round(x), y: round(y), width: targetWidth, height: targetHeight)
        panel.setFrame(newFrame, display: true, animate: false)
    }

    // MARK: - Notch Hover Trigger (300 ms configurable)

    private func startHoverMonitoring() {
        globalMouseMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            Task { @MainActor in
                self?.evaluateNotchHover()
            }
        }
        localMouseMoveMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
            Task { @MainActor in
                self?.evaluateNotchHover()
            }
            return event
        }
    }

    private func evaluateNotchHover() {
        guard let coordinator, coordinator.settings.notchHoverEnabled else { return }
        guard case .collapsed = mode else { return }

        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) else { return }

        // Notch zone: centered 220 pt wide, top 36 pt of screen (works on both notched and non-notched Macs)
        let notchHeight = max(34, screen.safeAreaInsets.top + 4)
        let notchZone = NSRect(
            x: screen.frame.midX - 110,
            y: screen.frame.maxY - notchHeight,
            width: 220,
            height: notchHeight
        )

        if notchZone.contains(mouse) {
            if hoverOpenWorkItem == nil {
                let delayMs = max(100, coordinator.settings.notchHoverDelayMs)
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.hoverOpenWorkItem = nil
                    if notchZone.contains(NSEvent.mouseLocation), case .collapsed = self.mode {
                        self.expand()
                    }
                }
                hoverOpenWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delayMs), execute: work)
            }
        } else {
            hoverOpenWorkItem?.cancel()
            hoverOpenWorkItem = nil
        }
    }

    private func installClickOutsideMonitor() {
        removeClickOutsideMonitor()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self, case .expanded = self.mode else { return }
                if let frame = self.panel?.frame, !frame.contains(NSEvent.mouseLocation) {
                    self.collapse()
                }
            }
        }
    }

    private func removeClickOutsideMonitor() {
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
            globalClickMonitor = nil
        }
    }

    private func screenForCursor() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main ?? NSScreen.screens.first
    }

    // MARK: - Keyboard Navigation inside Notch Shelf

    private func handlePanelKeyDown(_ event: NSEvent) -> Bool {
        guard case .expanded = mode, let coordinator else { return false }

        let keyCode = event.keyCode
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Escape: close inline sheet -> close detail pane -> collapse shelf
        if keyCode == 53 {
            if activeInlineSheet != nil {
                dismissInlineSheet()
            } else if isDetailPaneVisible {
                isDetailPaneVisible = false
                updatePanelFrame(on: lastHoveredScreen ?? screenForCursor())
            } else {
                collapse()
            }
            return true
        }

        // When an inline sheet is active, let the sheet handle typing / Return
        if activeInlineSheet != nil {
            return false
        }

        // Left / Right arrows move selection
        if keyCode == 123 { // Left
            coordinator.moveShelfSelection(by: -1)
            return true
        }
        if keyCode == 124 { // Right
            coordinator.moveShelfSelection(by: 1)
            return true
        }

        // Return / Shift+Return pastes selected clip
        if keyCode == 36 || keyCode == 76 {
            if let clip = coordinator.selectedShelfClip {
                let plainOnly = mods.contains(.shift)
                collapse()
                coordinator.pasteClipIntoPreviousApp(clip, plainTextOnly: plainOnly)
                return true
            }
        }

        // Space toggles detail pane (only when search field is empty or Shift/Command not held and not actively typing words)
        if keyCode == 49 && mods.isEmpty {
            let isEditingText = (panel?.firstResponder as? NSTextView)?.string.isEmpty == false
            if !isEditingText {
                toggleDetailPane()
                return true
            }
        }

        // Command shortcuts
        if mods.contains(.command) {
            // ⌘1 - ⌘9 pick filter chip
            let digitKeyCodes: [UInt16: Int] = [18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5, 26: 6, 28: 7, 25: 8]
            if let chipIdx = digitKeyCodes[keyCode] {
                coordinator.selectShelfChip(at: chipIdx)
                return true
            }
            // ⌘⌫ delete selected
            if keyCode == 51, let clip = coordinator.selectedShelfClip {
                coordinator.deleteClips([clip])
                return true
            }
            // ⌘D favorite
            if keyCode == 2, let clip = coordinator.selectedShelfClip {
                coordinator.toggleFavorite(clip)
                return true
            }
            // ⌘P pin
            if keyCode == 35, let clip = coordinator.selectedShelfClip {
                coordinator.togglePin(clip)
                return true
            }
        }

        return false
    }
}
