import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ClipshelfCore

public enum LibrarySidebarItem: Hashable {
    case all
    case favorites
    case recent
    case collection(UUID)
    case app(String)
    case kind(ClipKind)
}

public enum LibraryLayoutMode: String, CaseIterable {
    case grid
    case list
}

/// Full Library Window (min 900×600) with translucent system sidebar, grid/list toggle,
/// multi-select bulk actions, drag-to-reorder collections, drop clips onto collections, and Reading Pane.
public struct LibraryView: View {
    @ObservedObject public var coordinator: AppCoordinator

    @State private var layoutMode: LibraryLayoutMode = .grid
    @State private var selectedIDs: Set<UUID> = []
    @State private var lastClickedID: UUID?
    @State private var showNewCollectionSheet = false
    @State private var newCollectionName = ""
    @State private var newCollectionTint: CollectionTint = .blue
    @State private var draggingCollectionID: UUID?

    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var effectiveScheme: ColorScheme {
        coordinator.settings.appearance.preferredSwiftUIScheme ?? systemScheme
    }

    private var theme: ClipshelfTheme {
        ClipshelfTheme(colorScheme: effectiveScheme, increaseContrast: colorSchemeContrast == .increased)
    }

    private let gridColumns = [
        GridItem(.adaptive(minimum: 190, maximum: 260), spacing: ClipshelfTheme.cardGap)
    ]

    public var body: some View {
        NavigationSplitView {
            sidebarContent
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
        } detail: {
            if let openedClip = coordinator.openedReadingClip {
                ReadingPaneView(
                    clip: openedClip,
                    neighbors: coordinator.libraryClips,
                    coordinator: coordinator,
                    onClose: { coordinator.openedReadingClipID = nil },
                    onSelectNeighbor: { clip in
                        coordinator.openClipInReadingPane(clip)
                    }
                )
            } else {
                libraryMainContent
            }
        }
        .searchable(text: $coordinator.librarySearchQuery, placement: .toolbar, prompt: "Search clips, OCR text, domains...")
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                Picker("View", selection: $layoutMode) {
                    Image(systemName: "square.grid.2x2").tag(LibraryLayoutMode.grid)
                    Image(systemName: "list.bullet").tag(LibraryLayoutMode.list)
                }
                .pickerStyle(.segmented)
                .help("Switch between grid and list view")

                Button(action: { coordinator.notchController.showInlineSheet(.quickNote) }) {
                    Image(systemName: "square.and.pencil")
                }
                .help("Quick Note")
            }
        }
        .sheet(isPresented: $showNewCollectionSheet) {
            newCollectionModal
        }
        .preferredColorScheme(coordinator.settings.appearance.preferredSwiftUIScheme)
    }

    // MARK: - Translucent Native Sidebar

    private var sidebarContent: some View {
        List(selection: $coordinator.librarySelection) {
            Section {
                sidebarRow(title: "All", icon: "tray.full", count: coordinator.totalClipCount)
                    .tag(LibrarySidebarItem.all)
                sidebarRow(title: "Favorites", icon: "star.fill", count: coordinator.favoriteCount, iconTint: .yellow)
                    .tag(LibrarySidebarItem.favorites)
                sidebarRow(title: "Recent", icon: "clock", count: min(5, coordinator.recentOpenedCount))
                    .tag(LibrarySidebarItem.recent)
            }

            Section("Collections") {
                ForEach(coordinator.collections) { col in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(col.colorTint.color)
                            .frame(width: 9, height: 9)
                        Text(col.name)
                            .lineLimit(1)
                        Spacer()
                        Text("\(coordinator.collectionCounts[col.id] ?? 0)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .tag(LibrarySidebarItem.collection(col.id))
                    .onDrag {
                        draggingCollectionID = col.id
                        return NSItemProvider(object: "collection:\(col.id.uuidString)" as NSString)
                    }
                    .onDrop(of: [.plainText, .text, .utf8PlainText], isTargeted: nil) { providers in
                        handleCollectionDrop(providers: providers, targetCollection: col)
                    }
                }
                .onMove { source, destination in
                    coordinator.moveCollections(from: source, to: destination)
                }

                Button(action: { showNewCollectionSheet = true }) {
                    Label("New collection", systemImage: "plus")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            if !coordinator.sourceApps.isEmpty {
                Section("Apps") {
                    ForEach(coordinator.sourceApps) { app in
                        HStack(spacing: 8) {
                            Image(nsImage: AppIconCache.shared.icon(for: app.bundleID))
                                .resizable()
                                .frame(width: 16, height: 16)
                                .clipShape(RoundedRectangle(cornerRadius: 3))
                            Text(app.appName)
                                .lineLimit(1)
                            Spacer()
                            Text("\(app.count)")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .tag(LibrarySidebarItem.app(app.bundleID))
                    }
                }
            }

            Section("Types") {
                ForEach(ClipKind.allCases, id: \.self) { kind in
                    if let count = coordinator.kindCounts[kind], count > 0 {
                        sidebarRow(title: kind.displayName, icon: kind.symbolName, count: count)
                            .tag(LibrarySidebarItem.kind(kind))
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func sidebarRow(title: String, icon: String, count: Int, iconTint: Color? = nil) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(iconTint ?? .secondary)
                .frame(width: 18)
            Text(title)
                .lineLimit(1)
            Spacer()
            if count > 0 {
                Text("\(count)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Main Grid / List Content + Bulk Actions Bar

    private var libraryMainContent: some View {
        VStack(spacing: 0) {
            if selectedIDs.count > 1 {
                bulkActionsBar
            }

            if coordinator.libraryClips.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 36))
                        .foregroundStyle(.secondary)
                    Text("No clips found")
                        .font(.title3.weight(.semibold))
                    Text("Copy text, images, links, colors, or screenshots to fill your Clipshelf library.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if layoutMode == .grid {
                ScrollView {
                    LazyVGrid(columns: gridColumns, spacing: ClipshelfTheme.cardGap) {
                        ForEach(coordinator.libraryClips) { clip in
                            ClipCardView(
                                clip: clip,
                                slotNumber: coordinator.slotNumber(for: clip),
                                isSelected: selectedIDs.contains(clip.id),
                                collections: coordinator.collections,
                                blobStore: coordinator.database.blobStore,
                                actions: libraryCardActions(for: clip),
                                fixedSize: nil
                            )
                        }
                    }
                    .padding(16)
                }
            } else {
                libraryListView
            }
        }
        .background(theme.panelBG)
    }

    private var libraryListView: some View {
        List(coordinator.libraryClips, selection: $selectedIDs) { clip in
            HStack(spacing: 12) {
                Image(nsImage: AppIconCache.shared.icon(for: clip.sourceBundleID))
                    .resizable()
                    .frame(width: 20, height: 20)
                    .clipShape(RoundedRectangle(cornerRadius: 4))

                VStack(alignment: .leading, spacing: 2) {
                    Text(clip.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    HStack(spacing: 8) {
                        Text(clip.kind.displayName)
                        Text("·")
                        Text(clip.sourceAppName)
                        Text("·")
                        Text(clip.relativeTimeString())
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                }

                Spacer()

                if clip.isFavorite {
                    Image(systemName: "star.fill")
                        .foregroundStyle(.yellow)
                        .font(.system(size: 11))
                }

                Text(clip.formattedByteSize)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                coordinator.openClipInReadingPane(clip)
            }
        }
    }

    private var bulkActionsBar: some View {
        HStack(spacing: 12) {
            Text("\(selectedIDs.count) selected")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(theme.textPrimary)

            Spacer()

            Menu("Add to Collection") {
                ForEach(coordinator.collections) { col in
                    Button(col.name) {
                        coordinator.addClips(Array(selectedIDs), toCollection: col.id)
                    }
                }
            }
            .controlSize(.small)

            Button("Favorite") {
                let targets = coordinator.libraryClips.filter { selectedIDs.contains($0.id) }
                for clip in targets where !clip.isFavorite {
                    coordinator.toggleFavorite(clip)
                }
            }
            .controlSize(.small)

            Button("Copy as Multi-Clip") {
                let targets = coordinator.libraryClips.filter { selectedIDs.contains($0.id) }
                coordinator.createMultiClip(from: targets)
                selectedIDs.removeAll()
            }
            .controlSize(.small)

            Button("Delete", role: .destructive) {
                let targets = coordinator.libraryClips.filter { selectedIDs.contains($0.id) }
                coordinator.deleteClips(targets)
                selectedIDs.removeAll()
            }
            .controlSize(.small)

            Button("Clear") {
                selectedIDs.removeAll()
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(theme.surfaceRaised)
    }

    // MARK: - Selection & Drop Helpers

    private func libraryCardActions(for clip: Clip) -> ClipCardActions {
        var actions = coordinator.cardActions(fromNotch: false)
        actions.onSelect = { tapped in
            handleMultiSelectTap(tapped)
        }
        actions.onOpen = { tapped in
            coordinator.openClipInReadingPane(tapped)
        }
        actions.onPaste = { tapped, _ in
            coordinator.openClipInReadingPane(tapped)
        }
        return actions
    }

    private func handleMultiSelectTap(_ clip: Clip) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            if selectedIDs.contains(clip.id) {
                selectedIDs.remove(clip.id)
            } else {
                selectedIDs.insert(clip.id)
            }
            lastClickedID = clip.id
        } else if flags.contains(.shift),
                  let lastID = lastClickedID,
                  let startIdx = coordinator.libraryClips.firstIndex(where: { $0.id == lastID }),
                  let endIdx = coordinator.libraryClips.firstIndex(where: { $0.id == clip.id }) {
            let range = min(startIdx, endIdx)...max(startIdx, endIdx)
            for idx in range {
                selectedIDs.insert(coordinator.libraryClips[idx].id)
            }
        } else {
            selectedIDs = [clip.id]
            lastClickedID = clip.id
        }
    }

    private func handleCollectionDrop(providers: [NSItemProvider], targetCollection: ClipCollection) -> Bool {
        // Reorder if dragging another collection
        if let draggedID = draggingCollectionID, draggedID != targetCollection.id {
            var ids = coordinator.collections.map(\.id)
            if let fromIdx = ids.firstIndex(of: draggedID),
               let toIdx = ids.firstIndex(of: targetCollection.id) {
                ids.remove(at: fromIdx)
                ids.insert(draggedID, at: toIdx)
                coordinator.reorderCollections(ids)
            }
            draggingCollectionID = nil
            return true
        }
        // Assign selected clips if dropped onto collection
        if !selectedIDs.isEmpty {
            coordinator.addClips(Array(selectedIDs), toCollection: targetCollection.id)
            return true
        }
        return false
    }

    private var newCollectionModal: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Collection")
                .font(.headline)
            TextField("Collection name", text: $newCollectionName)
                .textFieldStyle(.roundedBorder)
            HStack(spacing: 10) {
                ForEach(CollectionTint.allCases, id: \.self) { tint in
                    Button(action: { newCollectionTint = tint }) {
                        Circle()
                            .fill(tint.color)
                            .frame(width: 24, height: 24)
                            .overlay(
                                Circle()
                                    .strokeBorder(newCollectionTint == tint ? Color.primary : Color.clear, lineWidth: 2)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { showNewCollectionSheet = false }
                Button("Create") {
                    let trimmed = newCollectionName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        coordinator.createCollection(name: trimmed, tint: newCollectionTint, assignClip: nil)
                        newCollectionName = ""
                        showNewCollectionSheet = false
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 340)
    }
}
