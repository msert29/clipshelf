import SwiftUI
import AppKit
import ServiceManagement
import ClipshelfCore

/// Native tabbed SwiftUI Settings scene implementing Section 8.
public struct SettingsView: View {
    @ObservedObject public var coordinator: AppCoordinator
    @ObservedObject public var settings: AppSettingsStore

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        self.settings = coordinator.settings
    }

    public var body: some View {
        TabView {
            GeneralSettingsTab(coordinator: coordinator, settings: settings)
                .tabItem { Label("General", systemImage: "gear") }

            ShortcutsSettingsTab(coordinator: coordinator, settings: settings)
                .tabItem { Label("Shortcuts", systemImage: "keyboard") }

            CaptureRulesSettingsTab(coordinator: coordinator, settings: settings)
                .tabItem { Label("Capture", systemImage: "shield.lefthalf.filled") }

            NotificationsSettingsTab(settings: settings)
                .tabItem { Label("Notifications", systemImage: "bell") }

            StorageSettingsTab(coordinator: coordinator, settings: settings)
                .tabItem { Label("Storage", systemImage: "internaldrive") }

            CollectionsSettingsTab(coordinator: coordinator)
                .tabItem { Label("Collections", systemImage: "folder") }

            AboutSettingsTab()
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 600, height: 460)
    }
}

// MARK: - General Tab

private struct GeneralSettingsTab: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var settings: AppSettingsStore
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section("Startup & Appearance") {
                Toggle("Launch Clipshelf at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        do {
                            if enabled {
                                try SMAppService.mainApp.register()
                            } else {
                                try SMAppService.mainApp.unregister()
                            }
                        } catch {
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }

                Picker("Appearance", selection: $settings.appearance) {
                    ForEach(AppearancePreference.allCases, id: \.self) { pref in
                        Text(pref.displayName).tag(pref)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("Notch Shelf") {
                Toggle("Open shelf on notch hover", isOn: $settings.notchHoverEnabled)
                HStack {
                    Text("Hover delay")
                    Slider(
                        value: Binding(
                            get: { Double(settings.notchHoverDelayMs) },
                            set: { settings.notchHoverDelayMs = Int($0) }
                        ),
                        in: 100...800,
                        step: 50
                    )
                    Text("\(settings.notchHoverDelayMs) ms")
                        .font(.system(.body, design: .monospaced))
                        .frame(width: 62, alignment: .trailing)
                }
                .disabled(!settings.notchHoverEnabled)
            }

            Section("Pasting & Templates") {
                Toggle("Restore previous pasteboard after pasting", isOn: $settings.restorePasteboardAfterPaste)
                TextField("Your Name (for {your_name} template)", text: $settings.userDisplayName)
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}

// MARK: - Shortcuts Tab

private struct ShortcutsSettingsTab: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var settings: AppSettingsStore
    @State private var recordingAction: HotkeyAction?

    var body: some View {
        Form {
            Section("Global Hotkeys") {
                ForEach(HotkeyAction.allCases, id: \.self) { action in
                    HStack {
                        Text(action.displayName)
                        Spacer()
                        ShortcutRecorderButton(
                            binding: settings.hotkeyBindings[action],
                            isRecording: recordingAction == action,
                            onStartRecording: { recordingAction = action },
                            onRecorded: { newBinding in
                                settings.hotkeyBindings[action] = newBinding
                                recordingAction = nil
                                coordinator.reregisterHotkeys()
                            }
                        )
                    }
                }

                HStack {
                    Spacer()
                    Button("Reset Defaults") {
                        settings.hotkeyBindings = AppSettingsStore.defaultHotkeyBindings()
                        coordinator.reregisterHotkeys()
                    }
                }
            }

            Section("Inline Shortcuts (;trigger)") {
                Toggle("Enable inline text expansion", isOn: $settings.inlineShortcutsEnabled)
                    .onChange(of: settings.inlineShortcutsEnabled) { _, _ in
                        coordinator.syncInlineShortcutService()
                    }
                HStack(spacing: 16) {
                    Text("Terminators:")
                    Toggle("Space", isOn: $settings.inlineTerminators.space)
                    Toggle("Tab", isOn: $settings.inlineTerminators.tab)
                    Toggle("Return", isOn: $settings.inlineTerminators.returnKey)
                    Toggle("Punctuation", isOn: $settings.inlineTerminators.punctuation)
                }
                .disabled(!settings.inlineShortcutsEnabled)
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}

private struct ShortcutRecorderButton: View {
    let binding: HotkeyBinding?
    let isRecording: Bool
    let onStartRecording: () -> Void
    let onRecorded: (HotkeyBinding) -> Void

    @State private var localMonitor: Any?

    var body: some View {
        Button(action: {
            onStartRecording()
            installMonitor()
        }) {
            Text(isRecording ? "Press shortcut…" : (binding.map(HotkeyManager.displayString(for:)) ?? "Not set"))
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .frame(minWidth: 110)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isRecording ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.15))
                )
        }
        .buttonStyle(.plain)
        .onDisappear { removeMonitor() }
    }

    private func installMonitor() {
        removeMonitor()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            let mods = HotkeyManager.carbonModifiers(from: event.modifierFlags)
            if event.keyCode == 53 && mods == 0 { // Escape cancels
                removeMonitor()
                return nil
            }
            if mods != 0 {
                let captured = HotkeyBinding(keyCode: UInt32(event.keyCode), modifiers: mods)
                removeMonitor()
                onRecorded(captured)
                return nil
            }
            return event
        }
    }

    private func removeMonitor() {
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
    }
}

// MARK: - Capture & Rules Tab

private struct CaptureRulesSettingsTab: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var settings: AppSettingsStore

    var body: some View {
        Form {
            Section("Privacy & Filtering") {
                Toggle("Sensitive content detection (keys, cards, JWTs, password managers)", isOn: $settings.rules.sensitiveDetection)
                Toggle("Manual capture mode (only capture via hotkey)", isOn: $settings.rules.manualCapture)

                HStack {
                    Toggle(
                        "Limit clip size",
                        isOn: Binding(
                            get: { settings.rules.sizeLimitMB != nil },
                            set: { settings.rules.sizeLimitMB = $0 ? 50 : nil }
                        )
                    )
                    Spacer()
                    if let limit = settings.rules.sizeLimitMB {
                        Slider(
                            value: Binding(
                                get: { Double(limit) },
                                set: { settings.rules.sizeLimitMB = Int($0) }
                            ),
                            in: 1...250,
                            step: 1
                        )
                        .frame(width: 180)
                        Text("\(limit) MB")
                            .font(.system(.body, design: .monospaced))
                            .frame(width: 56, alignment: .trailing)
                    }
                }
            }

            Section("Screenshot Folder Watch") {
                Toggle("Watch screenshot folder automatically", isOn: $settings.screenshotWatchEnabled)
                    .onChange(of: settings.screenshotWatchEnabled) { _, _ in
                        coordinator.screenshotWatcher.restart()
                    }
                HStack {
                    Text(settings.resolvedScreenshotFolder().path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Choose Folder…") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        panel.allowsMultipleSelection = false
                        if panel.runModal() == .OK, let url = panel.url {
                            settings.customScreenshotFolder = url.path
                            coordinator.screenshotWatcher.restart()
                        }
                    }
                }
            }

            Section("Enabled Clip Types") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120))], spacing: 8) {
                    ForEach(ClipKind.allCases.filter { $0 != .multi }, id: \.self) { kind in
                        Toggle(
                            kind.displayName,
                            isOn: Binding(
                                get: { !settings.rules.disabledKinds.contains(kind) },
                                set: { enabled in
                                    if enabled {
                                        settings.rules.disabledKinds.remove(kind)
                                    } else {
                                        settings.rules.disabledKinds.insert(kind)
                                    }
                                }
                            )
                        )
                    }
                }
            }

            Section("Ignored Applications") {
                if settings.rules.ignoredApps.isEmpty {
                    Text("No ignored apps configured.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(settings.rules.ignoredApps, id: \.self) { bundleID in
                        HStack {
                            Image(nsImage: AppIconCache.shared.icon(for: bundleID))
                                .resizable()
                                .frame(width: 16, height: 16)
                            Text(bundleID)
                            Spacer()
                            Button(role: .destructive) {
                                settings.rules.ignoredApps.removeAll { $0 == bundleID }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Button("Add Application…") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.applicationBundle]
                    panel.directoryURL = URL(fileURLWithPath: "/Applications")
                    if panel.runModal() == .OK, let url = panel.url,
                       let bundle = Bundle(url: url),
                       let bid = bundle.bundleIdentifier,
                       !settings.rules.ignoredApps.contains(bid) {
                        settings.rules.ignoredApps.append(bid)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}

// MARK: - Notifications Tab

private struct NotificationsSettingsTab: View {
    @ObservedObject var settings: AppSettingsStore

    var body: some View {
        Form {
            Section("Notch Toasts") {
                Toggle("Show copy toast in notch on every capture", isOn: $settings.showCopyToast)
                Toggle("Show skipped clip toast explaining which rule blocked a copy", isOn: $settings.showSkippedClipToast)
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}

// MARK: - Storage Tab

private struct StorageSettingsTab: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var settings: AppSettingsStore
    @State private var diskUsageString: String = "Calculating…"

    var body: some View {
        Form {
            Section("Retention") {
                Picker("Keep history for", selection: $settings.retentionPolicy) {
                    ForEach(RetentionPolicy.allCases, id: \.self) { policy in
                        Text(policy.displayName).tag(policy)
                    }
                }
                Text("Favorites, pinned clips, collection items, shortcuts, and reminders are never auto-purged.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Local Storage") {
                HStack {
                    Text("Total clips")
                    Spacer()
                    Text("\(coordinator.totalClipCount)")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Text("Disk usage")
                    Spacer()
                    Text(diskUsageString)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([coordinator.database.blobStore.baseDirectory])
                    }
                    Spacer()
                    Button("Purge Expired Now") {
                        coordinator.retentionManager.runPurge()
                        coordinator.reloadAllViews()
                        refreshDiskUsage()
                    }
                    Button("Clear Non-Favorites", role: .destructive) {
                        coordinator.clearHistory(scope: .allNonFavorites)
                        refreshDiskUsage()
                    }
                }
            }

            Section("Optional iCloud Sync (Private Database)") {
                Toggle("Sync clips & collections via CloudKit", isOn: $settings.cloudKitSyncEnabled)
                    .onChange(of: settings.cloudKitSyncEnabled) { _, enabled in
                        if enabled { coordinator.cloudKitSync.syncNowIfEnabled() }
                    }
                HStack {
                    Text("Status: \(coordinator.cloudKitSync.statusMessage)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if settings.cloudKitSyncEnabled {
                        Button("Sync Now") {
                            coordinator.cloudKitSync.syncNowIfEnabled()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding()
        .onAppear(perform: refreshDiskUsage)
    }

    private func refreshDiskUsage() {
        let bytes = coordinator.database.blobStore.totalDiskUsageBytes()
        diskUsageString = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

// MARK: - Collections Tab

private struct CollectionsSettingsTab: View {
    @ObservedObject var coordinator: AppCoordinator
    @State private var newName = ""
    @State private var newTint: CollectionTint = .blue

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("New collection name", text: $newName)
                    .textFieldStyle(.roundedBorder)
                Picker("Tint", selection: $newTint) {
                    ForEach(CollectionTint.allCases, id: \.self) { tint in
                        Text(tint.displayName).tag(tint)
                    }
                }
                .frame(width: 110)
                Button("Add") {
                    let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        coordinator.createCollection(name: trimmed, tint: newTint, assignClip: nil)
                        newName = ""
                    }
                }
            }

            List {
                ForEach(coordinator.collections) { col in
                    HStack(spacing: 10) {
                        Circle()
                            .fill(col.colorTint.color)
                            .frame(width: 12, height: 12)

                        TextField(
                            "Name",
                            text: Binding(
                                get: { col.name },
                                set: { updatedName in
                                    var copy = col
                                    copy.name = updatedName
                                    coordinator.updateCollection(copy)
                                }
                            )
                        )
                        .textFieldStyle(.plain)

                        Picker("", selection: Binding(
                            get: { col.colorTint },
                            set: { updatedTint in
                                var copy = col
                                copy.colorTint = updatedTint
                                coordinator.updateCollection(copy)
                            }
                        )) {
                            ForEach(CollectionTint.allCases, id: \.self) { tint in
                                Text(tint.displayName).tag(tint)
                            }
                        }
                        .frame(width: 100)

                        Button(role: .destructive) {
                            coordinator.deleteCollection(col)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(18)
    }
}

// MARK: - About Tab

private struct AboutSettingsTab: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "rectangle.stack.fill")
                .font(.system(size: 48))
                .foregroundStyle(Color.accentColor)
            Text("Clipshelf")
                .font(.title2.bold())
            Text("Visual, local-first clipboard history for macOS")
                .foregroundStyle(.secondary)
            Text("Version 1.0 · Zero telemetry · Local SQLite + FTS5 storage")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
