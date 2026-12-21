import SwiftUI
import AppKit
import Combine
import ClipshelfCore

public enum ShelfFilterChip: Equatable {
    case favorites
    case app(bundleID: String, name: String)
    case screenshots
    case all
    case collection(UUID)
}

public struct DateClipSection: Identifiable {
    public let id: String
    public let header: String
    public let clips: [Clip]
}

/// Central application coordinator connecting storage, capture pipeline, hotkeys, reminders,
/// inline expansion, and all UI surfaces (Notch Shelf, Quick Paste, Library, Menu Bar, Settings).
@MainActor
public final class AppCoordinator: ObservableObject {
    public let database: ClipDatabase
    public let settings: AppSettingsStore
    public let permissions = PermissionManager.shared
    public let pasteboardMonitor: PasteboardMonitor
    public let screenshotWatcher: ScreenshotWatcher
    public let retentionManager: RetentionManager
    public let pasteEngine: PasteEngine
    public let hotkeyManager: HotkeyManager
    public let reminderManager: ReminderManager
    public let inlineShortcutService: InlineShortcutService
    public let cloudKitSync: CloudKitSyncManager

    public let notchController = NotchPanelController()
    public let quickPasteController = QuickPastePanelController()
    public let libraryController = LibraryWindowController()
    public let statusBarController = StatusBarController()
    public let onboardingController = OnboardingWindowController()

    private var settingsWindow: NSWindow?
    private var previousFrontmostApp: NSRunningApplication?
    private var cancellables = Set<AnyCancellable>()

    // Published view state
    @Published public var shelfClips: [Clip] = []
    @Published public var quickPasteClips: [Clip] = []
    @Published public var libraryClips: [Clip] = []
    @Published public var collections: [ClipCollection] = []
    @Published public var collectionCounts: [UUID: Int] = [:]
    @Published public var sourceApps: [AppSourceSummary] = []
    @Published public var kindCounts: [ClipKind: Int] = [:]
    @Published public var totalClipCount: Int = 0
    @Published public var favoriteCount: Int = 0
    @Published public var recentOpenedCount: Int = 0
    @Published public var slotMapping: [Int: Clip] = [:]

    // Notch shelf state
    @Published public var shelfSearchQuery: String = ""
    @Published public var shelfFilterChip: ShelfFilterChip = .all
    @Published public var selectedShelfClipID: UUID?

    // Quick Paste state
    @Published public var quickPasteSearchQuery: String = ""
    @Published public var quickPasteFilterChip: ShelfFilterChip = .all
    @Published public var selectedQuickPasteClipID: UUID?

    // Library state
    @Published public var librarySelection: LibrarySidebarItem? = .all
    @Published public var librarySearchQuery: String = ""
    @Published public var openedReadingClipID: UUID?

    // Multi-clip collector buffer
    @Published public var multiClipBuffer: [Clip] = []

    public init() {
        let settingsStore = AppSettingsStore.shared
        self.settings = settingsStore
        do {
            self.database = try ClipDatabase()
        } catch {
            fatalError("Failed to initialize Clipshelf database: \(error)")
        }
        self.pasteboardMonitor = PasteboardMonitor(database: database, settings: settingsStore)
        self.screenshotWatcher = ScreenshotWatcher(database: database, settings: settingsStore)
        self.retentionManager = RetentionManager(database: database, settings: settingsStore)
        self.pasteEngine = PasteEngine(database: database, settings: settingsStore, monitor: pasteboardMonitor)
        self.hotkeyManager = HotkeyManager()
        self.reminderManager = ReminderManager(database: database)
        self.inlineShortcutService = InlineShortcutService(database: database, settings: settingsStore)
        self.cloudKitSync = CloudKitSyncManager(database: database, settings: settingsStore)

        setupBindings()
        configureControllers()
        reloadAllViews()
    }

    public func startServices() {
        pasteboardMonitor.delegate = self
        pasteboardMonitor.start()

        screenshotWatcher.delegate = self
        screenshotWatcher.start()

        retentionManager.startPeriodicPurge()
        reregisterHotkeys()
        syncInlineShortcutService()

        reminderManager.onReminderTriggered = { [weak self] clip in
            Task { @MainActor in
                self?.reloadAllViews()
                self?.notchController.expand(selecting: clip, openDetail: true)
            }
        }

        if !settings.hasCompletedOnboarding {
            onboardingController.show(coordinator: self)
        }
    }

    private func configureControllers() {
        notchController.configure(coordinator: self)
        quickPasteController.configure(coordinator: self)
        libraryController.configure(coordinator: self)
        statusBarController.configure(coordinator: self)

        hotkeyManager.onAction = { [weak self] action in
            Task { @MainActor in
                self?.handleHotkey(action)
            }
        }

        inlineShortcutService.onTriggerMatched = { [weak self] clip, match in
            Task { @MainActor in
                self?.handleInlineTrigger(clip: clip, match: match)
            }
        }
    }

    private func setupBindings() {
        // Live search & filter updates for Notch Shelf (< 50 ms via FTS5)
        $shelfSearchQuery
            .combineLatest($shelfFilterChip)
            .sink { [weak self] _, _ in
                DispatchQueue.main.async { self?.refreshShelfClips() }
            }
            .store(in: &cancellables)

        // Live search & filter updates for Quick Paste popover
        $quickPasteSearchQuery
            .combineLatest($quickPasteFilterChip)
            .sink { [weak self] _, _ in
                DispatchQueue.main.async { self?.refreshQuickPasteClips() }
            }
            .store(in: &cancellables)

        // Live search & sidebar updates for Library window
        $librarySearchQuery
            .combineLatest($librarySelection)
            .sink { [weak self] _, _ in
                DispatchQueue.main.async { self?.refreshLibraryClips() }
            }
            .store(in: &cancellables)

        // Re-check Accessibility & Screen Recording permissions and forward updates to all surfaces
        permissions.$hasAccessibility
            .removeDuplicates()
            .sink { [weak self] granted in
                self?.objectWillChange.send()
                if granted {
                    self?.syncInlineShortcutService()
                }
            }
            .store(in: &cancellables)

        permissions.$hasScreenRecording
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
    }

    // MARK: - Computed Selections

    public var selectedShelfClip: Clip? {
        guard let id = selectedShelfClipID else { return shelfClips.first }
        return shelfClips.first(where: { $0.id == id }) ?? shelfClips.first
    }

    public var selectedQuickPasteClip: Clip? {
        guard let id = selectedQuickPasteClipID else { return quickPasteClips.first }
        return quickPasteClips.first(where: { $0.id == id }) ?? quickPasteClips.first
    }

    public var openedReadingClip: Clip? {
        guard let id = openedReadingClipID else { return nil }
        return libraryClips.first(where: { $0.id == id }) ?? (try? database.fetchClip(id: id))
    }

    public func slotNumber(for clip: Clip) -> Int? {
        if let custom = clip.keyboardSlot { return custom }
        return slotMapping.first(where: { $0.value.id == clip.id })?.key
    }

    // MARK: - Reload & Filter Queries

    public func reloadAllViews() {
        collections = (try? database.fetchCollections()) ?? []
        collectionCounts = (try? database.collectionClipCounts()) ?? [:]
        sourceApps = (try? database.sourceAppSummaries()) ?? []
        kindCounts = (try? database.kindCounts()) ?? [:]
        totalClipCount = (try? database.totalClipCount()) ?? 0
        favoriteCount = (try? database.favoriteCount()) ?? 0
        recentOpenedCount = ((try? database.search(filter: ClipFilter(recentOpenedOnly: true, limit: 5))) ?? []).count
        slotMapping = (try? database.fetchRecentForSlots(limit: 10)) ?? [:]

        refreshShelfClips()
        refreshQuickPasteClips()
        refreshLibraryClips()
        inlineShortcutService.reloadTriggers()
        statusBarController.updateIcon()
    }

    public func refreshShelfClips() {
        let filter = makeClipFilter(search: shelfSearchQuery, chip: shelfFilterChip, limit: 250)
        shelfClips = (try? database.search(filter: filter)) ?? []
        if let sel = selectedShelfClipID, !shelfClips.contains(where: { $0.id == sel }) {
            selectedShelfClipID = shelfClips.first?.id
        } else if selectedShelfClipID == nil {
            selectedShelfClipID = shelfClips.first?.id
        }
    }

    public func refreshQuickPasteClips() {
        let filter = makeClipFilter(search: quickPasteSearchQuery, chip: quickPasteFilterChip, limit: 150)
        quickPasteClips = (try? database.search(filter: filter)) ?? []
        if let sel = selectedQuickPasteClipID, !quickPasteClips.contains(where: { $0.id == sel }) {
            selectedQuickPasteClipID = quickPasteClips.first?.id
        } else if selectedQuickPasteClipID == nil {
            selectedQuickPasteClipID = quickPasteClips.first?.id
        }
    }

    public func refreshLibraryClips() {
        var filter = ClipFilter(searchQuery: librarySearchQuery, limit: 500)
        switch librarySelection ?? .all {
        case .all:
            break
        case .favorites:
            filter.favoritesOnly = true
        case .recent:
            filter.recentOpenedOnly = true
            filter.limit = 5
        case .collection(let id):
            filter.collectionID = id
        case .app(let bundleID):
            filter.sourceBundleID = bundleID
        case .kind(let kind):
            filter.kind = kind
        }
        libraryClips = (try? database.search(filter: filter)) ?? []
    }

    private func makeClipFilter(search: String, chip: ShelfFilterChip, limit: Int) -> ClipFilter {
        var filter = ClipFilter(searchQuery: search, limit: limit)
        switch chip {
        case .all: break
        case .favorites: filter.favoritesOnly = true
        case .screenshots: filter.kind = .screenshot
        case .app(let bundleID, _): filter.sourceBundleID = bundleID
        case .collection(let id): filter.collectionID = id
        }
        return filter
    }

    public func groupedShelfClips() -> [DateClipSection] {
        let cal = Calendar.current
        let dayFmt = DateFormatter()
        dayFmt.dateFormat = "EEE, MMM d"

        var sections: [DateClipSection] = []
        var currentHeader: String?
        var bucket: [Clip] = []

        func label(for date: Date) -> String {
            if cal.isDateInToday(date) { return "Today" }
            if cal.isDateInYesterday(date) { return "Yesterday" }
            return dayFmt.string(from: date)
        }

        for clip in shelfClips {
            let hdr = label(for: clip.lastCopiedAt)
            if hdr == currentHeader {
                bucket.append(clip)
            } else {
                if let prev = currentHeader, !bucket.isEmpty {
                    sections.append(DateClipSection(id: prev, header: prev, clips: bucket))
                }
                currentHeader = hdr
                bucket = [clip]
            }
        }
        if let last = currentHeader, !bucket.isEmpty {
            sections.append(DateClipSection(id: last, header: last, clips: bucket))
        }
        return sections
    }

    // MARK: - Selection Navigation

    public func moveShelfSelection(by delta: Int) {
        guard !shelfClips.isEmpty else { return }
        let idx = shelfClips.firstIndex(where: { $0.id == selectedShelfClipID }) ?? 0
        let next = max(0, min(shelfClips.count - 1, idx + delta))
        selectedShelfClipID = shelfClips[next].id
    }

    public func moveQuickPasteSelection(by delta: Int) {
        guard !quickPasteClips.isEmpty else { return }
        let idx = quickPasteClips.firstIndex(where: { $0.id == selectedQuickPasteClipID }) ?? 0
        let next = max(0, min(quickPasteClips.count - 1, idx + delta))
        selectedQuickPasteClipID = quickPasteClips[next].id
    }

    public func selectShelfChip(at index: Int) {
        // Order: 0=Favorites, 1=Apps(if any), 2=Screenshots, 3=All, 4+=Collections
        switch index {
        case 0: shelfFilterChip = .favorites
        case 1:
            if let topApp = sourceApps.first {
                shelfFilterChip = .app(bundleID: topApp.bundleID, name: topApp.appName)
            }
        case 2: shelfFilterChip = .screenshots
        case 3: shelfFilterChip = .all
        default:
            let colIdx = index - 4
            if colIdx >= 0 && colIdx < collections.count {
                shelfFilterChip = .collection(collections[colIdx].id)
            }
        }
    }

    // MARK: - Focus Tracking, Pasting & Hotkeys

    public func capturePreviousFrontmostApp() {
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousFrontmostApp = front
        }
    }

    public func reregisterHotkeys() {
        hotkeyManager.register(bindings: settings.hotkeyBindings)
    }

    public func syncInlineShortcutService() {
        inlineShortcutService.reloadTriggers()
        if settings.inlineShortcutsEnabled && permissions.hasAccessibility {
            _ = inlineShortcutService.start()
        } else {
            inlineShortcutService.stop()
        }
    }

    private func handleHotkey(_ action: HotkeyAction) {
        switch action {
        case .quickPaste:
            quickPasteController.toggle()
        case .notchShelf:
            notchController.toggleExpanded()
        case .libraryWindow:
            openLibraryWindow()
        case .manualCapture:
            pasteboardMonitor.captureManually()
        case .multiClipAdd:
            addLatestClipToMultiCollector()
        default:
            if let slot = action.slotIndex {
                pasteSlotDirectly(slot)
            }
        }
    }

    /// ⌃⌘0–9 direct slot paste without opening any UI (shows small notch toast confirming "Pasted ‹title›").
    public func pasteSlotDirectly(_ slot: Int) {
        capturePreviousFrontmostApp()
        let slots = (try? database.fetchRecentForSlots(limit: 10)) ?? [:]
        guard let clip = slots[slot] else { return }
        pasteClipIntoPreviousApp(clip, plainTextOnly: false, showPastedToast: true)
    }

    public func pasteClipIntoPreviousApp(_ clip: Clip, plainTextOnly: Bool, showPastedToast: Bool = false) {
        // Check for template user variables in text clips before pasting
        if let text = clip.plainText, !text.isEmpty,
           (clip.kind == .text || clip.kind == .richText || clip.kind == .code) {
            let userVars = TemplateProcessor.userPromptVariables(in: text)
            if !userVars.isEmpty {
                notchController.showInlineSheet(
                    .templateVariables(clip: clip, variables: userVars, triggerBackspaceCount: nil, terminator: nil)
                )
                return
            }
            let autoVars = TemplateProcessor.extractVariables(from: text)
            if !autoVars.isEmpty {
                let currentPB = NSPasteboard.general.string(forType: .string) ?? ""
                let rendered = TemplateProcessor.render(
                    template: text,
                    yourName: settings.userDisplayName,
                    clipboardText: currentPB
                )
                pasteEngine.paste(clip: clip, into: previousFrontmostApp, format: .plainText, overrideText: rendered)
                if showPastedToast {
                    notchController.showToast(.pasted("Pasted \(clip.title)"), duration: 1.3)
                }
                return
            }
        }

        pasteEngine.paste(
            clip: clip,
            into: previousFrontmostApp,
            format: plainTextOnly ? .plainText : .defaultFormat
        )
        if showPastedToast {
            notchController.showToast(.pasted("Pasted \(clip.title)"), duration: 1.3)
        }
    }

    public func copyClip(_ clip: Clip, format: CopyFormat = .defaultFormat) {
        pasteEngine.copyToPasteboard(clip: clip, format: format)
    }

    private func handleInlineTrigger(clip: Clip, match: TriggerMatchResult) {
        capturePreviousFrontmostApp()
        if let text = clip.plainText, !text.isEmpty {
            let userVars = TemplateProcessor.userPromptVariables(in: text)
            if !userVars.isEmpty {
                notchController.showInlineSheet(
                    .templateVariables(
                        clip: clip,
                        variables: userVars,
                        triggerBackspaceCount: match.backspaceCount,
                        terminator: String(match.terminator)
                    )
                )
                return
            }
            let currentPB = NSPasteboard.general.string(forType: .string) ?? ""
            let rendered = TemplateProcessor.render(
                template: text,
                yourName: settings.userDisplayName,
                clipboardText: currentPB
            )
            pasteEngine.expandInlineShortcut(
                backspaceCount: match.backspaceCount,
                clip: clip,
                renderedText: rendered,
                trailingTerminator: match.terminator
            )
        } else {
            pasteEngine.expandInlineShortcut(
                backspaceCount: match.backspaceCount,
                clip: clip,
                renderedText: nil,
                trailingTerminator: nil
            )
        }
    }

    public func completeTemplatePaste(
        clip: Clip,
        userValues: [String: String],
        triggerBackspaceCount: Int?,
        terminator: String?
    ) {
        let template = clip.plainText ?? clip.title
        let currentPB = NSPasteboard.general.string(forType: .string) ?? ""
        let rendered = TemplateProcessor.render(
            template: template,
            userValues: userValues,
            yourName: settings.userDisplayName,
            clipboardText: currentPB
        )

        if let bs = triggerBackspaceCount {
            if let app = previousFrontmostApp {
                app.activate(options: [])
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(80)) { [weak self] in
                self?.pasteEngine.expandInlineShortcut(
                    backspaceCount: bs,
                    clip: clip,
                    renderedText: rendered,
                    trailingTerminator: terminator?.first
                )
            }
        } else {
            pasteEngine.paste(clip: clip, into: previousFrontmostApp, format: .plainText, overrideText: rendered)
        }
    }

    // MARK: - Window Navigation

    public func openLibraryWindow(selecting clipID: UUID? = nil) {
        notchController.collapse()
        quickPasteController.close()
        libraryController.showWindow(selecting: clipID)
    }

    public func openClipInReadingPane(_ clip: Clip) {
        try? database.markOpened(clipID: clip.id)
        openedReadingClipID = clip.id
        openLibraryWindow(selecting: clip.id)
        reloadAllViews()
    }

    public func openSettingsWindow() {
        notchController.collapse()
        quickPasteController.close()
        if settingsWindow == nil {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 600, height: 480),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            win.title = "Clipshelf Settings"
            win.isReleasedWhenClosed = false
            win.center()
            win.contentView = NSHostingView(rootView: SettingsView(coordinator: self))
            settingsWindow = win
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func openOnboardingWindow() {
        onboardingController.show(coordinator: self)
    }

    // MARK: - Clip Mutations & Tools

    public func updateClip(_ clip: Clip) {
        try? database.update(clip)
        reloadAllViews()
    }

    public func deleteClips(_ clips: [Clip]) {
        try? database.delete(ids: clips.map(\.id))
        if let opened = openedReadingClipID, clips.contains(where: { $0.id == opened }) {
            openedReadingClipID = nil
        }
        reloadAllViews()
    }

    public func toggleFavorite(_ clip: Clip) {
        var copy = clip
        copy.isFavorite.toggle()
        try? database.update(copy)
        reloadAllViews()
    }

    public func togglePin(_ clip: Clip) {
        var copy = clip
        copy.isPinned.toggle()
        try? database.update(copy)
        reloadAllViews()
    }

    public func assignKeyboardSlot(_ slot: Int?, to clip: Clip) {
        var copy = clip
        copy.keyboardSlot = slot
        try? database.update(copy)
        reloadAllViews()
    }

    public func setInlineTrigger(_ trigger: String?, for clip: Clip) {
        var copy = clip
        copy.inlineTrigger = trigger
        try? database.update(copy)
        reloadAllViews()
    }

    public func setReminder(_ reminder: ClipReminder?, for clip: Clip) {
        reminderManager.setReminder(reminder, for: clip)
        reloadAllViews()
        if let reminder {
            notchController.showToast(.info("Reminder: \(reminder.descriptionText)"), duration: 1.6)
        }
    }

    // MARK: - Collections

    public func createCollection(name: String, tint: CollectionTint, assignClip: Clip?) {
        let col = ClipCollection(name: name, colorTint: tint, sortIndex: collections.count)
        try? database.upsertCollection(col)
        if let assignClip {
            try? database.addClips([assignClip.id], toCollection: col.id)
        }
        reloadAllViews()
    }

    public func updateCollection(_ collection: ClipCollection) {
        try? database.upsertCollection(collection)
        reloadAllViews()
    }

    public func deleteCollection(_ collection: ClipCollection) {
        try? database.deleteCollection(id: collection.id)
        if case .collection(let id) = shelfFilterChip, id == collection.id {
            shelfFilterChip = .all
        }
        if case .collection(let id) = librarySelection, id == collection.id {
            librarySelection = .all
        }
        reloadAllViews()
    }

    public func toggleCollection(_ collection: ClipCollection, for clip: Clip) {
        if clip.collectionIDs.contains(collection.id) {
            try? database.removeClip(clip.id, fromCollection: collection.id)
        } else {
            try? database.addClips([clip.id], toCollection: collection.id)
        }
        reloadAllViews()
    }

    public func addClips(_ clipIDs: [UUID], toCollection collectionID: UUID) {
        try? database.addClips(clipIDs, toCollection: collectionID)
        reloadAllViews()
    }

    public func reorderCollections(_ orderedIDs: [UUID]) {
        try? database.reorderCollections(orderedIDs)
        reloadAllViews()
    }

    public func moveCollections(from source: IndexSet, to destination: Int) {
        var ids = collections.map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        reorderCollections(ids)
    }

    // MARK: - Quick Note, Multi-Clip, Color Picker, Region OCR

    public func createQuickNote(text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let clip = Clip(
            kind: .text,
            sourceBundleID: Bundle.main.bundleIdentifier ?? "com.clipshelf.app",
            sourceAppName: "Clipshelf",
            title: ClipClassifier.deriveTitle(from: trimmed),
            plainText: trimmed,
            byteSize: Int64(trimmed.utf8.count),
            contentHash: BlobStore.sha256Hex("note:\(trimmed):\(Date().timeIntervalSince1970)")
        )
        _ = try? database.insertOrDedupe(clip)
        reloadAllViews()
    }

    public func addLatestClipToMultiCollector() {
        if let latest = shelfClips.first ?? ((try? database.search(filter: ClipFilter(limit: 1)))?.first) {
            if !multiClipBuffer.contains(where: { $0.id == latest.id }) {
                multiClipBuffer.append(latest)
            }
            notchController.showInlineSheet(.multiClipCollector)
        }
    }

    public func removeFromMultiClipCollector(_ clip: Clip) {
        multiClipBuffer.removeAll { $0.id == clip.id }
    }

    public func clearMultiClipCollector() {
        multiClipBuffer.removeAll()
    }

    public func commitMultiClipCollector() {
        createMultiClip(from: multiClipBuffer)
        multiClipBuffer.removeAll()
    }

    public func createMultiClip(from clips: [Clip]) {
        guard clips.count >= 2 else { return }
        let combinedText = clips.compactMap { $0.plainText ?? $0.url ?? $0.colorHex ?? $0.title }.joined(separator: "\n")
        let multi = Clip(
            kind: .multi,
            sourceBundleID: Bundle.main.bundleIdentifier ?? "com.clipshelf.app",
            sourceAppName: "Clipshelf",
            title: "\(clips.count) items",
            plainText: combinedText,
            byteSize: clips.reduce(0) { $0 + $1.byteSize },
            childIDs: clips.map(\.id),
            contentHash: BlobStore.sha256Hex("multi:" + clips.map(\.id.uuidString).joined(separator: ","))
        )
        _ = try? database.insertOrDedupe(multi)
        pasteEngine.copyToPasteboard(clip: multi)
        reloadAllViews()
    }

    public func runColorPicker() {
        let sampler = NSColorSampler()
        sampler.show { [weak self] selectedColor in
            guard let color = selectedColor?.usingColorSpace(.sRGB) else { return }
            let parsed = ParsedColor(
                r: Double(color.redComponent),
                g: Double(color.greenComponent),
                b: Double(color.blueComponent),
                a: Double(color.alphaComponent)
            )
            let hex = parsed.hexString
            Task { @MainActor [weak self] in
                guard let self else { return }
                let clip = Clip(
                    kind: .color,
                    sourceBundleID: Bundle.main.bundleIdentifier ?? "com.clipshelf.app",
                    sourceAppName: "Color Picker",
                    title: hex,
                    plainText: hex,
                    colorHex: hex,
                    byteSize: Int64(hex.utf8.count),
                    contentHash: BlobStore.sha256Hex("color:\(hex)")
                )
                _ = try? self.database.insertOrDedupe(clip)
                self.pasteEngine.copyToPasteboard(clip: clip)
                self.reloadAllViews()
                self.notchController.showToast(.copied(clip))
            }
        }
    }

    public func runRegionOCRCapture() {
        ScreenCaptureTool.captureTextRegion { [weak self] text in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard let text, !text.isEmpty else {
                    self.notchController.showToast(.info("No text recognized in selection"), duration: 1.5)
                    return
                }
                let clip = Clip(
                    kind: .text,
                    sourceBundleID: Bundle.main.bundleIdentifier ?? "com.clipshelf.app",
                    sourceAppName: "Text Capture",
                    title: ClipClassifier.deriveTitle(from: text),
                    plainText: text,
                    byteSize: Int64(text.utf8.count),
                    ocrText: text,
                    contentHash: BlobStore.sha256Hex("ocr:\(text)")
                )
                _ = try? self.database.insertOrDedupe(clip)
                self.pasteEngine.copyToPasteboard(clip: clip)
                self.reloadAllViews()
                self.notchController.showToast(.copied(clip))
            }
        }
    }

    // MARK: - Image Operations (Resize, Convert, Remove Background)

    public func resizeImage(_ clip: Clip, scale: Double) {
        guard let blobPath = clip.blobPath else { return }
        let url = database.blobStore.url(for: blobPath)
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self,
                  let (data, size) = try? ImageProcessor.resizeByScale(imageURL: url, scale: scale, format: .png) else { return }
            await self.saveDerivedImageClip(
                from: clip,
                data: data,
                ext: "png",
                pixelSize: size,
                suffix: "\(Int(scale * 100))%"
            )
        }
    }

    public func resizeImage(_ clip: Clip, width: Int, height: Int) {
        guard let blobPath = clip.blobPath else { return }
        let url = database.blobStore.url(for: blobPath)
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self,
                  let (data, size) = try? ImageProcessor.resize(imageURL: url, targetWidth: width, targetHeight: height, format: .png) else { return }
            await self.saveDerivedImageClip(
                from: clip,
                data: data,
                ext: "png",
                pixelSize: size,
                suffix: "\(width)×\(height)"
            )
        }
    }

    public func convertImage(_ clip: Clip, to format: ImageExportFormat) {
        guard let blobPath = clip.blobPath else { return }
        let url = database.blobStore.url(for: blobPath)
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self,
                  let (data, size) = try? ImageProcessor.convert(imageURL: url, to: format) else { return }
            await self.saveDerivedImageClip(
                from: clip,
                data: data,
                ext: format.fileExtension,
                pixelSize: size,
                suffix: format.displayName
            )
        }
    }

    public func removeBackground(for clip: Clip) {
        guard let blobPath = clip.blobPath else { return }
        let url = database.blobStore.url(for: blobPath)
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            do {
                let (data, size) = try ImageProcessor.removeBackground(imageURL: url)
                await self.saveDerivedImageClip(
                    from: clip,
                    data: data,
                    ext: "png",
                    pixelSize: size,
                    suffix: "No BG"
                )
            } catch {
                await MainActor.run {
                    self.notchController.showToast(.info("Background removal failed"), duration: 1.8)
                }
            }
        }
    }

    private func saveDerivedImageClip(
        from original: Clip,
        data: Data,
        ext: String,
        pixelSize: PixelSize,
        suffix: String
    ) async {
        let newID = UUID()
        guard let savedBlob = try? database.blobStore.saveBlob(data, fileExtension: ext, id: newID) else { return }
        var thumbPath: String?
        if let thumb = ImageProcessor.generateThumbnailData(from: data, maxPixelSize: 512) {
            thumbPath = try? database.blobStore.saveBlob(thumb.data, fileExtension: thumb.ext)
        }
        let derived = Clip(
            id: newID,
            kind: .image,
            sourceBundleID: original.sourceBundleID,
            sourceAppName: original.sourceAppName,
            title: "\(original.title) (\(suffix))",
            blobPath: savedBlob,
            thumbnailPath: thumbPath,
            pixelSize: pixelSize,
            byteSize: Int64(data.count),
            contentHash: BlobStore.sha256Hex(data)
        )
        _ = try? database.insertOrDedupe(derived)
        await MainActor.run {
            self.pasteEngine.copyToPasteboard(clip: derived)
            self.reloadAllViews()
            self.notchController.showToast(.copied(derived))
        }
    }

    public func clearHistory(scope: ClearHistoryScope) {
        _ = try? database.clearHistory(scope: scope)
        ThumbnailLoader.shared.clearCache()
        reloadAllViews()
    }

    // MARK: - Shared Card Action Factory

    public func cardActions(fromNotch: Bool, closeQuickPaste: Bool = false) -> ClipCardActions {
        ClipCardActions(
            onSelect: { [weak self] clip in
                guard let self else { return }
                if fromNotch {
                    self.selectedShelfClipID = clip.id
                } else if closeQuickPaste {
                    self.selectedQuickPasteClipID = clip.id
                }
            },
            onOpen: { [weak self] clip in
                guard let self else { return }
                if fromNotch {
                    self.selectedShelfClipID = clip.id
                    self.notchController.isDetailPaneVisible = true
                    self.notchController.updatePanelFrame(on: nil)
                } else {
                    self.openClipInReadingPane(clip)
                }
            },
            onPaste: { [weak self] clip, plainOnly in
                guard let self else { return }
                if fromNotch { self.notchController.collapse() }
                if closeQuickPaste { self.quickPasteController.close() }
                self.pasteClipIntoPreviousApp(clip, plainTextOnly: plainOnly)
            },
            onCopyOCRText: { [weak self] clip in
                self?.copyClip(clip, format: .ocrText)
                self?.notchController.showToast(.info("Copied OCR text"), duration: 1.3)
            },
            onToggleFavorite: { [weak self] clip in self?.toggleFavorite(clip) },
            onTogglePin: { [weak self] clip in self?.togglePin(clip) },
            onToggleCollection: { [weak self] clip, col in self?.toggleCollection(col, for: clip) },
            onNewCollectionForClip: { [weak self] clip in
                self?.notchController.showInlineSheet(.newCollection(assignToClip: clip))
            },
            onAssignKeyboardSlot: { [weak self] clip, slot in self?.assignKeyboardSlot(slot, to: clip) },
            onAddInlineShortcut: { [weak self] clip in
                self?.notchController.showInlineSheet(.addInlineShortcut(clip))
            },
            onQuickReminder: { [weak self] clip, reminder in self?.setReminder(reminder, for: clip) },
            onPickReminderDate: { [weak self] clip in
                self?.notchController.showInlineSheet(.pickReminderDate(clip))
            },
            onResizeImage: { [weak self] clip, scale in self?.resizeImage(clip, scale: scale) },
            onCustomResizeImage: { [weak self] clip in
                self?.notchController.showInlineSheet(.customResize(clip))
            },
            onConvertImage: { [weak self] clip, fmt in self?.convertImage(clip, to: fmt) },
            onRemoveBackground: { [weak self] clip in self?.removeBackground(for: clip) },
            onDelete: { [weak self] clip in self?.deleteClips([clip]) }
        )
    }
}

// MARK: - PasteboardMonitorDelegate

extension AppCoordinator: PasteboardMonitorDelegate {
    nonisolated public func pasteboardMonitor(_ monitor: PasteboardMonitor, didCapture clip: Clip, wasDeduped: Bool) {
        Task { @MainActor in
            self.reloadAllViews()
            if self.settings.showCopyToast {
                self.notchController.showToast(.copied(clip))
            }
        }
    }

    nonisolated public func pasteboardMonitor(_ monitor: PasteboardMonitor, didUpdateEnrichedClip clip: Clip) {
        Task { @MainActor in
            self.reloadAllViews()
        }
    }

    nonisolated public func pasteboardMonitor(_ monitor: PasteboardMonitor, didSkip reason: SkipReason) {
        Task { @MainActor in
            if self.settings.showSkippedClipToast {
                self.notchController.showToast(.skipped(reason.userMessage), duration: 2.0)
            }
        }
    }
}

// MARK: - ScreenshotWatcherDelegate

extension AppCoordinator: ScreenshotWatcherDelegate {
    nonisolated public func screenshotWatcher(_ watcher: ScreenshotWatcher, didImportScreenshot clip: Clip) {
        Task { @MainActor in
            self.reloadAllViews()
            if self.settings.showCopyToast {
                self.notchController.showToast(.copied(clip))
            }
        }
    }

    nonisolated public func screenshotWatcher(_ watcher: ScreenshotWatcher, didUpdateEnrichedScreenshot clip: Clip) {
        Task { @MainActor in
            self.reloadAllViews()
        }
    }
}
