import SwiftUI
import ClipshelfCore

/// Quick Paste popover content: auto-focused search, filter chips, and 3-column scrolling card grid.
public struct QuickPasteView: View {
    @ObservedObject public var controller: QuickPastePanelController
    @ObservedObject public var coordinator: AppCoordinator

    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @FocusState private var searchFocused: Bool

    private var effectiveScheme: ColorScheme {
        coordinator.settings.appearance.preferredSwiftUIScheme ?? systemScheme
    }

    private var theme: ClipshelfTheme {
        ClipshelfTheme(colorScheme: effectiveScheme, increaseContrast: colorSchemeContrast == .increased)
    }

    private let columns = [
        GridItem(.flexible(), spacing: ClipshelfTheme.cardGap),
        GridItem(.flexible(), spacing: ClipshelfTheme.cardGap),
        GridItem(.flexible(), spacing: ClipshelfTheme.cardGap)
    ]

    public var body: some View {
        VStack(spacing: 10) {
            // Search field
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(theme.textSecondary)

                TextField("Search clipboard history", text: $coordinator.quickPasteSearchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .foregroundStyle(theme.textPrimary)
                    .focused($searchFocused)
                    .accessibilityLabel("Search clipboard history")

                if !coordinator.quickPasteSearchQuery.isEmpty {
                    Button(action: { coordinator.quickPasteSearchQuery = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(Capsule().fill(theme.surfaceRaised))

            // Chip row: ★ Favorites, History N, user collections with counts
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    quickChip(
                        icon: "star.fill",
                        title: nil,
                        count: nil,
                        selected: coordinator.quickPasteFilterChip == .favorites
                    ) {
                        coordinator.quickPasteFilterChip = .favorites
                    }

                    quickChip(
                        icon: nil,
                        title: "History",
                        count: coordinator.totalClipCount,
                        selected: coordinator.quickPasteFilterChip == .all
                    ) {
                        coordinator.quickPasteFilterChip = .all
                    }

                    ForEach(coordinator.collections) { col in
                        let selected = coordinator.quickPasteFilterChip == .collection(col.id)
                        let count = coordinator.collectionCounts[col.id] ?? 0
                        Button(action: { coordinator.quickPasteFilterChip = .collection(col.id) }) {
                            HStack(spacing: 4) {
                                Text(col.name)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.white)
                                Text("\(count)")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(Color.white.opacity(0.75))
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 26)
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
                }
            }

            // 3-column card grid
            if coordinator.quickPasteClips.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 22))
                        .foregroundStyle(theme.textSecondary)
                    Text("No matching clips")
                        .font(.system(size: 13))
                        .foregroundStyle(theme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: ClipshelfTheme.cardGap) {
                            ForEach(coordinator.quickPasteClips) { clip in
                                ClipCardView(
                                    clip: clip,
                                    slotNumber: coordinator.slotNumber(for: clip),
                                    isSelected: coordinator.selectedQuickPasteClipID == clip.id,
                                    collections: coordinator.collections,
                                    blobStore: coordinator.database.blobStore,
                                    actions: coordinator.cardActions(fromNotch: false, closeQuickPaste: true),
                                    fixedSize: nil
                                )
                                .id(clip.id)
                            }
                        }
                        .padding(2)
                    }
                    .onChange(of: coordinator.selectedQuickPasteClipID) { _, newID in
                        if let newID {
                            proxy.scrollTo(newID, anchor: .center)
                        }
                    }
                }
            }

            // Hint footer
            HStack(spacing: 12) {
                if !coordinator.permissions.hasAccessibility {
                    Button(action: { coordinator.permissions.requestAccessibilityPrompt() }) {
                        Label("Grant Accessibility to paste", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.yellow))
                    }
                    .buttonStyle(.plain)
                } else {
                    Text("↩ Paste · ⇧↩ Plain text · Esc Close")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textSecondary)
                }
                Spacer()
            }
        }
        .padding(14)
        .frame(width: QuickPastePanelController.popoverSize.width, height: QuickPastePanelController.popoverSize.height)
        .background(
            RoundedRectangle(cornerRadius: ClipshelfTheme.popoverRadius, style: .continuous)
                .fill(theme.popoverBG)
                .overlay(
                    RoundedRectangle(cornerRadius: ClipshelfTheme.popoverRadius, style: .continuous)
                        .strokeBorder(theme.popoverBorder, lineWidth: 1)
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: ClipshelfTheme.popoverRadius, style: .continuous))
        .onChange(of: controller.isVisible) { _, visible in
            if visible {
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(40)) {
                    searchFocused = true
                }
            }
        }
        .preferredColorScheme(coordinator.settings.appearance.preferredSwiftUIScheme)
    }

    private func quickChip(
        icon: String?,
        title: String?,
        count: Int?,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                }
                if let title {
                    Text(title)
                        .font(.system(size: 11.5, weight: .medium))
                }
                if let count {
                    Text("\(count)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(selected ? theme.chipSelectedFG.opacity(0.65) : theme.textSecondary)
                }
            }
            .foregroundStyle(selected ? theme.chipSelectedFG : theme.chipIdleFG)
            .padding(.horizontal, title == nil ? 9 : 11)
            .frame(height: 26)
            .background(Capsule().fill(selected ? theme.chipSelectedBG : theme.chipIdleBG))
        }
        .buttonStyle(.plain)
    }
}
