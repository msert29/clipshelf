import SwiftUI
import AppKit
import ClipshelfCore

/// Root SwiftUI container hosted inside the borderless transparent Notch NSPanel.
public struct NotchShelfContainerView: View {
    @ObservedObject public var controller: NotchPanelController
    @ObservedObject public var coordinator: AppCoordinator

    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var effectiveScheme: ColorScheme {
        coordinator.settings.appearance.preferredSwiftUIScheme ?? systemScheme
    }

    private var theme: ClipshelfTheme {
        ClipshelfTheme(colorScheme: effectiveScheme, increaseContrast: colorSchemeContrast == .increased)
    }

    public var body: some View {
        ZStack(alignment: .top) {
            switch controller.mode {
            case .collapsed:
                Color.clear
            case .toast(let payload):
                toastPillView(payload)
                    .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .top)))
            case .expanded:
                expandedStackView
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(ClipshelfTheme.notchSpring(reduceMotion: reduceMotion), value: controller.mode)
        .animation(ClipshelfTheme.notchSpring(reduceMotion: reduceMotion), value: controller.isDetailPaneVisible)
        .preferredColorScheme(coordinator.settings.appearance.preferredSwiftUIScheme)
    }

    // MARK: - Live-Activity Copy / Skip / Paste Toast Pill

    @ViewBuilder
    private func toastPillView(_ payload: NotchToastPayload) -> some View {
        let isHovering = controller.isToastHovered
        HStack(spacing: 10) {
            switch payload {
            case .copied(let clip):
                Image(nsImage: AppIconCache.shared.icon(for: clip.sourceBundleID))
                    .resizable()
                    .frame(width: 18, height: 18)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

                Text(clip.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 6)

                if isHovering {
                    HStack(spacing: 6) {
                        toastActionButton(symbol: "bell", label: "Add reminder") {
                            controller.showInlineSheet(.pickReminderDate(clip))
                        }
                        toastActionButton(symbol: "folder", label: "Add to collection") {
                            controller.showInlineSheet(.newCollection(assignToClip: clip))
                        }
                        toastActionButton(
                            symbol: clip.isFavorite ? "star.fill" : "star",
                            label: "Favorite",
                            tint: clip.isFavorite ? .yellow : theme.textPrimary
                        ) {
                            coordinator.toggleFavorite(clip)
                        }
                        toastActionButton(
                            symbol: clip.isPinned ? "pin.fill" : "pin",
                            label: "Pin"
                        ) {
                            coordinator.togglePin(clip)
                        }
                    }
                    .transition(.opacity)
                } else {
                    Text(clip.kind.displayName)
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textSecondary)
                }

            case .skipped(let message):
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)

            case .pasted(let message):
                Image(systemName: "doc.on.clipboard.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(theme.accent)
                Text(message)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)

            case .info(let message):
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.green)
                Text(message)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 24)
        .frame(width: isHovering ? 460 : 368, height: isHovering ? 48 : 44)
        .background(
            NotchShape(earRadius: 10, bottomRadius: 18)
                .fill(theme.panelBG)
                .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
        )
        .onHover { hovering in
            controller.setToastHovered(hovering)
        }
        .onTapGesture {
            if case .copied(let clip) = payload {
                controller.expand(selecting: clip, openDetail: false)
            }
        }
    }

    private func toastActionButton(
        symbol: String,
        label: String,
        tint: Color? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Circle()
                .fill(theme.surfaceRaised)
                .frame(width: 28, height: 28)
                .overlay(
                    Image(systemName: symbol)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(tint ?? theme.textPrimary)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: - Expanded Notch Shelf + Optional Detail Pane

    private var expandedStackView: some View {
        VStack(spacing: NotchPanelController.detailGap) {
            // Main notch shelf
            ZStack {
                NotchShape(earRadius: 10, bottomRadius: ClipshelfTheme.panelBottomRadius)
                    .fill(theme.panelBG)
                    .shadow(color: .black.opacity(0.55), radius: 22, y: 10)

                Group {
                    if let sheet = controller.activeInlineSheet {
                        NotchInlineSheetHost(sheet: sheet, controller: controller, coordinator: coordinator)
                    } else {
                        mainShelfContent
                    }
                }
                .padding(.horizontal, 26) // 10 pt ears + 16 pt panel padding
                .padding(.top, 14)
                .padding(.bottom, 16)
            }
            .frame(width: NotchPanelController.expandedWidth, height: NotchPanelController.expandedHeight)

            // Detail pane slides directly below the shelf (16 pt gap)
            if controller.isDetailPaneVisible,
               controller.activeInlineSheet == nil,
               let selectedClip = coordinator.selectedShelfClip {
                DetailPaneView(
                    clip: selectedClip,
                    coordinator: coordinator,
                    onClose: {
                        controller.isDetailPaneVisible = false
                        controller.updatePanelFrame(on: nil)
                    }
                )
                .frame(width: NotchPanelController.expandedWidth - 20, height: NotchPanelController.detailPaneHeight)
                .background(
                    RoundedRectangle(cornerRadius: ClipshelfTheme.panelBottomRadius, style: .continuous)
                        .fill(theme.panelBG)
                        .shadow(color: .black.opacity(0.55), radius: 20, y: 10)
                )
                .clipShape(RoundedRectangle(cornerRadius: ClipshelfTheme.panelBottomRadius, style: .continuous))
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onHover { hovering in
            controller.setShelfHovered(hovering)
        }
    }

    // MARK: - Shelf Rows (Row 1 Search + Tools, Row 2 Chips, Row 3 Card Strip)

    private var mainShelfContent: some View {
        VStack(spacing: 12) {
            // Row 1: Search field + round tool buttons
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(theme.textSecondary)

                    TextField("Search", text: $coordinator.shelfSearchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5))
                        .foregroundStyle(theme.textPrimary)
                        .accessibilityLabel("Search clipboard history")

                    if !coordinator.shelfSearchQuery.isEmpty {
                        Button(action: { coordinator.shelfSearchQuery = "" }) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(theme.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(Capsule().fill(theme.surfaceRaised))

                // Permission chip if Accessibility missing
                if !coordinator.permissions.hasAccessibility {
                    Button(action: { coordinator.permissions.requestAccessibilityPrompt() }) {
                        Label("Grant access", systemImage: "hand.raised")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(Capsule().fill(Color.yellow))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Grant Accessibility access")
                }

                // Round tool buttons: Quick Note, Text Capture/OCR, Color Picker, Open Library
                roundToolButton(symbol: "pencil", label: "Quick Note") {
                    controller.showInlineSheet(.quickNote)
                }
                roundToolButton(symbol: "text.viewfinder", label: "Text Capture OCR") {
                    controller.collapse()
                    coordinator.runRegionOCRCapture()
                }
                roundToolButton(symbol: "eyedropper", label: "Color Picker") {
                    controller.collapse()
                    coordinator.runColorPicker()
                }
                roundToolButton(symbol: "arrow.up.right", label: "Open Library") {
                    controller.collapse()
                    coordinator.openLibraryWindow()
                }
            }

            // Row 2: Filter chips (horizontal scroll)
            filterChipRow

            // Row 3: Horizontal-scrolling card strip with sticky date headers
            cardStripRow
        }
    }

    private func roundToolButton(symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle()
                .fill(theme.surfaceRaised)
                .frame(width: ClipshelfTheme.roundButtonSize, height: ClipshelfTheme.roundButtonSize)
                .overlay(
                    Image(systemName: symbol)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                )
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    @State private var showAppsPopover = false

    private var filterChipRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // ★ Favorites
                chipButton(
                    icon: "star.fill",
                    title: "Favorites",
                    count: coordinator.favoriteCount > 0 ? coordinator.favoriteCount : nil,
                    isSelected: coordinator.shelfFilterChip == .favorites
                ) {
                    coordinator.shelfFilterChip = .favorites
                }

                // ⊞ Apps (popover to filter by source app)
                Button(action: {
                    showAppsPopover.toggle()
                    controller.isPopoverActive = showAppsPopover
                }) {
                    HStack(spacing: 5) {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 11, weight: .semibold))
                        if case .app(_, let appName) = coordinator.shelfFilterChip {
                            Text(appName)
                        } else {
                            Text("Apps")
                        }
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isAppChipSelected ? theme.chipSelectedFG : theme.chipIdleFG)
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(Capsule().fill(isAppChipSelected ? theme.chipSelectedBG : theme.chipIdleBG))
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showAppsPopover, arrowEdge: .bottom) {
                    appsFilterPopover
                }
                .onChange(of: showAppsPopover) { _, open in
                    controller.isPopoverActive = open
                }

                // ⧉ Screenshots
                chipButton(
                    icon: "rectangle.on.rectangle",
                    title: "Screenshots",
                    count: coordinator.kindCounts[.screenshot],
                    isSelected: coordinator.shelfFilterChip == .screenshots
                ) {
                    coordinator.shelfFilterChip = .screenshots
                }

                // All
                chipButton(
                    icon: nil,
                    title: "All",
                    count: coordinator.totalClipCount,
                    isSelected: coordinator.shelfFilterChip == .all
                ) {
                    coordinator.shelfFilterChip = .all
                }

                // User collections as tinted capsules
                ForEach(coordinator.collections) { col in
                    let selected = coordinator.shelfFilterChip == .collection(col.id)
                    let count = coordinator.collectionCounts[col.id] ?? 0
                    Button(action: { coordinator.shelfFilterChip = .collection(col.id) }) {
                        HStack(spacing: 5) {
                            Text(col.name)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white)
                            if count > 0 {
                                Text("\(count)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.white.opacity(0.75))
                            }
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background(
                            Capsule()
                                .fill(col.colorTint.color)
                                .overlay(
                                    Capsule()
                                        .strokeBorder(selected ? Color.white : Color.clear, lineWidth: 1.5)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }

                // + New Collection
                Button(action: { controller.showInlineSheet(.newCollection(assignToClip: nil)) }) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                        .frame(width: 28, height: 28)
                        .background(Capsule().fill(theme.surfaceRaised))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("New collection")
            }
        }
    }

    private var isAppChipSelected: Bool {
        if case .app = coordinator.shelfFilterChip { return true }
        return false
    }

    private var appsFilterPopover: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Filter by App")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.top, 6)

            ScrollView {
                VStack(spacing: 2) {
                    ForEach(coordinator.sourceApps) { app in
                        Button(action: {
                            coordinator.shelfFilterChip = .app(bundleID: app.bundleID, name: app.appName)
                            showAppsPopover = false
                        }) {
                            HStack(spacing: 8) {
                                Image(nsImage: AppIconCache.shared.icon(for: app.bundleID))
                                    .resizable()
                                    .frame(width: 16, height: 16)
                                Text(app.appName)
                                    .font(.system(size: 12.5))
                                    .lineLimit(1)
                                Spacer()
                                Text("\(app.count)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 220)
        }
        .padding(6)
        .frame(width: 210)
    }

    private func chipButton(
        icon: String?,
        title: String,
        count: Int?,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                if let count {
                    Text("\(count)")
                        .font(.system(size: 11))
                        .foregroundStyle(isSelected ? theme.chipSelectedFG.opacity(0.65) : theme.textSecondary)
                }
            }
            .foregroundStyle(isSelected ? theme.chipSelectedFG : theme.chipIdleFG)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Capsule().fill(isSelected ? theme.chipSelectedBG : theme.chipIdleBG))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Horizontal Card Strip with Sticky Date Headers

    private var cardStripRow: some View {
        let grouped = coordinator.groupedShelfClips()
        return Group {
            if grouped.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "clipboard")
                        .font(.system(size: 24))
                        .foregroundStyle(theme.textSecondary)
                    Text(coordinator.shelfSearchQuery.isEmpty ? "Copy anything to start your shelf" : "No matching clips")
                        .font(.system(size: 13))
                        .foregroundStyle(theme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14, pinnedViews: [.sectionHeaders]) {
                            ForEach(grouped) { section in
                                Section {
                                    HStack(spacing: ClipshelfTheme.cardGap) {
                                        ForEach(section.clips) { clip in
                                            ClipCardView(
                                                clip: clip,
                                                slotNumber: coordinator.slotNumber(for: clip),
                                                isSelected: coordinator.selectedShelfClipID == clip.id,
                                                collections: coordinator.collections,
                                                blobStore: coordinator.database.blobStore,
                                                actions: coordinator.cardActions(fromNotch: true),
                                                fixedSize: ClipshelfTheme.stripCardSize
                                            )
                                            .id(clip.id)
                                        }
                                    }
                                    .padding(.top, 22)
                                } header: {
                                    Text(section.header)
                                        .font(.system(size: 11.5, weight: .bold))
                                        .foregroundStyle(theme.textSecondary)
                                        .padding(.vertical, 2)
                                        .padding(.horizontal, 4)
                                        .background(theme.panelBG.opacity(0.92))
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .onChange(of: coordinator.selectedShelfClipID) { _, newID in
                        if let newID {
                            withAnimation(.easeOut(duration: 0.16)) {
                                proxy.scrollTo(newID, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
    }
}
