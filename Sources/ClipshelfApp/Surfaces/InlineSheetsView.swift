import SwiftUI
import AppKit
import ClipshelfCore

/// Renders all inline sheets directly inside the Notch Shelf (never a separate window),
/// sharing one header: bold 15 pt title + subtitle (source icon + clip title) + top-right ✕ / white ✓ confirm pair.
public struct NotchInlineSheetHost: View {
    public let sheet: NotchInlineSheet
    @ObservedObject public var controller: NotchPanelController
    @ObservedObject public var coordinator: AppCoordinator

    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var effectiveScheme: ColorScheme {
        coordinator.settings.appearance.preferredSwiftUIScheme ?? systemScheme
    }

    private var theme: ClipshelfTheme {
        ClipshelfTheme(colorScheme: effectiveScheme, increaseContrast: colorSchemeContrast == .increased)
    }

    public var body: some View {
        switch sheet {
        case .quickNote:
            QuickNoteInlineSheet(theme: theme, onCancel: controller.dismissInlineSheet) { text in
                coordinator.createQuickNote(text: text)
                controller.dismissInlineSheet()
            }

        case .addInlineShortcut(let clip):
            InlineShortcutSheet(clip: clip, theme: theme, coordinator: coordinator, onCancel: controller.dismissInlineSheet) { trigger in
                coordinator.setInlineTrigger(trigger, for: clip)
                controller.dismissInlineSheet()
            }

        case .pickReminderDate(let clip):
            ReminderDatePickerSheet(clip: clip, theme: theme, onCancel: controller.dismissInlineSheet) { date in
                coordinator.setReminder(.date(date), for: clip)
                controller.dismissInlineSheet()
            }

        case .multiClipCollector:
            MultiClipCollectorSheet(theme: theme, coordinator: coordinator, onDiscard: {
                coordinator.clearMultiClipCollector()
                controller.dismissInlineSheet()
            }, onSave: {
                coordinator.commitMultiClipCollector()
                controller.dismissInlineSheet()
            })

        case .newCollection(let assignToClip):
            NewCollectionInlineSheet(assignToClip: assignToClip, theme: theme, onCancel: controller.dismissInlineSheet) { name, tint in
                coordinator.createCollection(name: name, tint: tint, assignClip: assignToClip)
                controller.dismissInlineSheet()
            }

        case .customResize(let clip):
            CustomResizeInlineSheet(clip: clip, theme: theme, onCancel: controller.dismissInlineSheet) { w, h in
                coordinator.resizeImage(clip, width: w, height: h)
                controller.dismissInlineSheet()
            }

        case .templateVariables(let clip, let variables, let backspaceCount, let terminator):
            TemplateVariablesInlineSheet(
                clip: clip,
                variables: variables,
                theme: theme,
                onCancel: controller.dismissInlineSheet
            ) { values in
                controller.collapse()
                coordinator.completeTemplatePaste(
                    clip: clip,
                    userValues: values,
                    triggerBackspaceCount: backspaceCount,
                    terminator: terminator
                )
            }
        }
    }
}

// MARK: - Shared Inline Sheet Header

private struct InlineSheetHeader: View {
    let title: String
    let subtitleClip: Clip?
    let subtitleText: String?
    let theme: ClipshelfTheme
    let canConfirm: Bool
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(theme.textPrimary)

                if let clip = subtitleClip {
                    HStack(spacing: 5) {
                        Image(nsImage: AppIconCache.shared.icon(for: clip.sourceBundleID))
                            .resizable()
                            .frame(width: 13, height: 13)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                        Text(clip.title)
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.textSecondary)
                            .lineLimit(1)
                    }
                } else if let subtitleText {
                    Text(subtitleText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            // Top-right confirm pair: dark ✕ circle + white ✓ circle
            HStack(spacing: 8) {
                Button(action: onCancel) {
                    Circle()
                        .fill(theme.surfaceRaised)
                        .frame(width: ClipshelfTheme.roundButtonSize, height: ClipshelfTheme.roundButtonSize)
                        .overlay(
                            Image(systemName: "xmark")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(theme.textPrimary)
                        )
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Cancel")

                Button(action: onConfirm) {
                    Circle()
                        .fill(canConfirm ? theme.chipSelectedBG : theme.surfaceRaised.opacity(0.6))
                        .frame(width: ClipshelfTheme.roundButtonSize, height: ClipshelfTheme.roundButtonSize)
                        .overlay(
                            Image(systemName: "checkmark")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(canConfirm ? theme.chipSelectedFG : theme.textSecondary)
                        )
                }
                .buttonStyle(.plain)
                .disabled(!canConfirm)
                .keyboardShortcut(.defaultAction)
                .accessibilityLabel("Confirm")
            }
        }
    }
}

// MARK: - 1. Quick Note

private struct QuickNoteInlineSheet: View {
    let theme: ClipshelfTheme
    let onCancel: () -> Void
    let onConfirm: (String) -> Void

    @State private var noteText = ""

    var body: some View {
        VStack(spacing: 12) {
            InlineSheetHeader(
                title: "Quick Note",
                subtitleClip: nil,
                subtitleText: "Saved as a text clip",
                theme: theme,
                canConfirm: !noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                onCancel: onCancel,
                onConfirm: { onConfirm(noteText) }
            )

            TextEditor(text: $noteText)
                .font(.system(size: 13.5))
                .foregroundStyle(theme.textPrimary)
                .scrollContentBackground(.hidden)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.surfaceRaised))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - 2. Add Inline Shortcut (`;` prefix + unique validation)

private struct InlineShortcutSheet: View {
    let clip: Clip
    let theme: ClipshelfTheme
    let coordinator: AppCoordinator
    let onCancel: () -> Void
    let onConfirm: (String?) -> Void

    @State private var triggerBody: String
    @State private var validationMessage: String?

    init(
        clip: Clip,
        theme: ClipshelfTheme,
        coordinator: AppCoordinator,
        onCancel: @escaping () -> Void,
        onConfirm: @escaping (String?) -> Void
    ) {
        self.clip = clip
        self.theme = theme
        self.coordinator = coordinator
        self.onCancel = onCancel
        self.onConfirm = onConfirm
        let existing = clip.inlineTrigger ?? ""
        _triggerBody = State(initialValue: existing.hasPrefix(";") ? String(existing.dropFirst()) : existing)
    }

    private var fullTrigger: String {
        let cleaned = triggerBody.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "" : ";\(cleaned)"
    }

    private var isValid: Bool {
        let cleaned = triggerBody.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return clip.inlineTrigger != nil } // allow clearing existing
        if cleaned.contains(" ") { return false }
        return (try? coordinator.database.isInlineTriggerAvailable(fullTrigger, excludingClipID: clip.id)) ?? true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            InlineSheetHeader(
                title: "Add inline shortcut",
                subtitleClip: clip,
                subtitleText: nil,
                theme: theme,
                canConfirm: isValid,
                onCancel: onCancel,
                onConfirm: {
                    onConfirm(fullTrigger.isEmpty ? nil : fullTrigger)
                }
            )

            Spacer()

            HStack(spacing: 8) {
                Text(";")
                    .font(.system(size: 18, weight: .bold, design: .monospaced))
                    .foregroundStyle(theme.textPrimary)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.surfaceRaised))

                TextField("update", text: $triggerBody)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16, design: .monospaced))
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.surfaceRaised))
                    .onSubmit {
                        if isValid { onConfirm(fullTrigger.isEmpty ? nil : fullTrigger) }
                    }
            }

            if !triggerBody.isEmpty && !isValid {
                Text(triggerBody.contains(" ") ? "Trigger cannot contain spaces." : "Trigger \"\(fullTrigger)\" is already in use.")
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
            } else {
                Text("Type \(fullTrigger.isEmpty ? ";trigger" : fullTrigger) followed by a space in any app to expand this clip.")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.textSecondary)
            }

            Spacer()
        }
    }
}

// MARK: - 3. Pick Date & Time Reminder

private struct ReminderDatePickerSheet: View {
    let clip: Clip
    let theme: ClipshelfTheme
    let onCancel: () -> Void
    let onConfirm: (Date) -> Void

    @State private var selectedDayOffset: Int = 0
    @State private var hour: Int = 9
    @State private var minute: Int = 0

    private let dayOffsets = Array(0..<14)

    init(clip: Clip, theme: ClipshelfTheme, onCancel: @escaping () -> Void, onConfirm: @escaping (Date) -> Void) {
        self.clip = clip
        self.theme = theme
        self.onCancel = onCancel
        self.onConfirm = onConfirm
        let nextHour = Calendar.current.date(byAdding: .hour, value: 1, to: Date()) ?? Date()
        let comps = Calendar.current.dateComponents([.hour], from: nextHour)
        _hour = State(initialValue: comps.hour ?? 9)
        _minute = State(initialValue: 0)
    }

    private func dateForOffset(_ offset: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: Date())) ?? Date()
    }

    private func dayLabels(for offset: Int) -> (top: String, bottom: String) {
        let date = dateForOffset(offset)
        let monthDay = DateFormatter()
        monthDay.dateFormat = "MMM d"
        if offset == 0 { return ("Today", monthDay.string(from: date)) }
        if offset == 1 { return ("Tmrw", monthDay.string(from: date)) }
        let weekday = DateFormatter()
        weekday.dateFormat = "EEE"
        let dayNum = DateFormatter()
        dayNum.dateFormat = "d"
        return (weekday.string(from: date), dayNum.string(from: date))
    }

    private var computedDate: Date {
        let baseDay = dateForOffset(selectedDayOffset)
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: baseDay)
        comps.hour = hour
        comps.minute = minute
        return Calendar.current.date(from: comps) ?? Date().addingTimeInterval(3600)
    }

    var body: some View {
        VStack(spacing: 16) {
            InlineSheetHeader(
                title: "Pick date & time",
                subtitleClip: clip,
                subtitleText: nil,
                theme: theme,
                canConfirm: true,
                onCancel: onCancel,
                onConfirm: { onConfirm(computedDate) }
            )

            // Horizontally scrolling day chips
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(dayOffsets, id: \.self) { offset in
                        let labels = dayLabels(for: offset)
                        let selected = selectedDayOffset == offset
                        Button(action: { selectedDayOffset = offset }) {
                            VStack(spacing: 2) {
                                Text(labels.top)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(selected ? theme.accent : theme.textSecondary)
                                Text(labels.bottom)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(theme.textPrimary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(theme.surfaceRaised)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(selected ? theme.accent : Color.clear, lineWidth: 1.5)
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Hour : Minute steppers (− 09 + : − 00 +)
            HStack(spacing: 14) {
                timeStepper(value: $hour, range: 0...23, step: 1, label: "Hour")
                Text(":")
                    .font(.system(size: 20, weight: .bold, design: .monospaced))
                    .foregroundStyle(theme.textSecondary)
                timeStepper(value: $minute, range: 0...55, step: 5, label: "Minute")
            }

            Spacer(minLength: 0)
        }
    }

    private func timeStepper(value: Binding<Int>, range: ClosedRange<Int>, step: Int, label: String) -> some View {
        HStack(spacing: 14) {
            Button(action: {
                let next = value.wrappedValue - step
                value.wrappedValue = next < range.lowerBound ? range.upperBound : next
            }) {
                Image(systemName: "minus")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(theme.textPrimary)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Decrease \(label)")

            Text(String(format: "%02d", value.wrappedValue))
                .font(.system(size: 18, weight: .semibold, design: .monospaced))
                .foregroundStyle(theme.textPrimary)
                .frame(width: 34)

            Button(action: {
                let next = value.wrappedValue + step
                value.wrappedValue = next > range.upperBound ? range.lowerBound : next
            }) {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(theme.textPrimary)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Increase \(label)")
        }
        .padding(.horizontal, 10)
        .frame(height: 44)
        .background(Capsule().fill(theme.surfaceRaised))
    }
}

// MARK: - 4. Multi-Clip Collector

private struct MultiClipCollectorSheet: View {
    let theme: ClipshelfTheme
    @ObservedObject var coordinator: AppCoordinator
    let onDiscard: () -> Void
    let onSave: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            InlineSheetHeader(
                title: "\(coordinator.multiClipBuffer.count) items",
                subtitleClip: nil,
                subtitleText: "Save collected clips as one multi-clip",
                theme: theme,
                canConfirm: coordinator.multiClipBuffer.count >= 2,
                onCancel: onDiscard,
                onConfirm: onSave
            )

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(coordinator.multiClipBuffer.enumerated()), id: \.element.id) { idx, clip in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("#\(idx + 1)")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(theme.accent)
                                Spacer()
                                Button(action: { coordinator.removeFromMultiClipCollector(clip) }) {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(theme.textSecondary)
                                }
                                .buttonStyle(.plain)
                            }
                            Text(clip.title)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)
                                .lineLimit(3)
                            Spacer()
                            Text(clip.kind.displayName)
                                .font(.system(size: 10))
                                .foregroundStyle(theme.textSecondary)
                        }
                        .padding(10)
                        .frame(width: 140, height: 118)
                        .background(RoundedRectangle(cornerRadius: 12).fill(theme.surfaceRaised))
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - 5. New Collection Inline Sheet

private struct NewCollectionInlineSheet: View {
    let assignToClip: Clip?
    let theme: ClipshelfTheme
    let onCancel: () -> Void
    let onConfirm: (String, CollectionTint) -> Void

    @State private var name = ""
    @State private var selectedTint: CollectionTint = .blue

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            InlineSheetHeader(
                title: "New collection",
                subtitleClip: assignToClip,
                subtitleText: assignToClip == nil ? "Organize clips with a tinted capsule" : nil,
                theme: theme,
                canConfirm: !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                onCancel: onCancel,
                onConfirm: { onConfirm(name.trimmingCharacters(in: .whitespacesAndNewlines), selectedTint) }
            )

            TextField("Collection name", text: $name)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .foregroundStyle(theme.textPrimary)
                .padding(.horizontal, 14)
                .frame(height: 42)
                .background(RoundedRectangle(cornerRadius: 10).fill(theme.surfaceRaised))
                .onSubmit {
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { onConfirm(trimmed, selectedTint) }
                }

            HStack(spacing: 12) {
                ForEach(CollectionTint.allCases, id: \.self) { tint in
                    Button(action: { selectedTint = tint }) {
                        Circle()
                            .fill(tint.color)
                            .frame(width: 28, height: 28)
                            .overlay(
                                Circle()
                                    .strokeBorder(selectedTint == tint ? Color.white : Color.clear, lineWidth: 2)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tint.displayName)
                }
            }
            Spacer()
        }
    }
}

// MARK: - 6. Custom Image Resize Sheet

private struct CustomResizeInlineSheet: View {
    let clip: Clip
    let theme: ClipshelfTheme
    let onCancel: () -> Void
    let onConfirm: (Int, Int) -> Void

    @State private var widthText: String
    @State private var heightText: String
    @State private var lockAspect = true

    private let aspectRatio: Double

    init(clip: Clip, theme: ClipshelfTheme, onCancel: @escaping () -> Void, onConfirm: @escaping (Int, Int) -> Void) {
        self.clip = clip
        self.theme = theme
        self.onCancel = onCancel
        self.onConfirm = onConfirm
        let w = clip.pixelSize?.width ?? 1024
        let h = clip.pixelSize?.height ?? 1024
        _widthText = State(initialValue: "\(w)")
        _heightText = State(initialValue: "\(h)")
        self.aspectRatio = h > 0 ? Double(w) / Double(h) : 1.0
    }

    private var parsedSize: (Int, Int)? {
        guard let w = Int(widthText), let h = Int(heightText), w > 0, h > 0, w <= 16000, h <= 16000 else {
            return nil
        }
        return (w, h)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            InlineSheetHeader(
                title: "Resize image",
                subtitleClip: clip,
                subtitleText: nil,
                theme: theme,
                canConfirm: parsedSize != nil,
                onCancel: onCancel,
                onConfirm: {
                    if let (w, h) = parsedSize { onConfirm(w, h) }
                }
            )

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Width (px)")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textSecondary)
                    TextField("Width", text: $widthText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14, design: .monospaced))
                        .foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 12)
                        .frame(width: 120, height: 38)
                        .background(RoundedRectangle(cornerRadius: 10).fill(theme.surfaceRaised))
                        .onChange(of: widthText) { _, newVal in
                            if lockAspect, let w = Int(newVal), w > 0 {
                                heightText = "\(max(1, Int(round(Double(w) / aspectRatio))))"
                            }
                        }
                }

                Text("×")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(theme.textSecondary)
                    .padding(.top, 16)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Height (px)")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textSecondary)
                    TextField("Height", text: $heightText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14, design: .monospaced))
                        .foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 12)
                        .frame(width: 120, height: 38)
                        .background(RoundedRectangle(cornerRadius: 10).fill(theme.surfaceRaised))
                }

                Toggle("Lock ratio", isOn: $lockAspect)
                    .toggleStyle(.checkbox)
                    .foregroundStyle(theme.textPrimary)
                    .padding(.top, 16)
            }
            Spacer()
        }
    }
}

// MARK: - 7. Template Variables Prompt Sheet

private struct TemplateVariablesInlineSheet: View {
    let clip: Clip
    let variables: [String]
    let theme: ClipshelfTheme
    let onCancel: () -> Void
    let onConfirm: ([String: String]) -> Void

    @State private var values: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            InlineSheetHeader(
                title: "Fill template variables",
                subtitleClip: clip,
                subtitleText: nil,
                theme: theme,
                canConfirm: true,
                onCancel: onCancel,
                onConfirm: { onConfirm(values) }
            )

            ScrollView {
                VStack(spacing: 10) {
                    ForEach(variables, id: \.self) { variable in
                        HStack(spacing: 10) {
                            Text("{\(variable)}")
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundStyle(theme.accent)
                                .frame(width: 110, alignment: .trailing)

                            TextField(variable, text: Binding(
                                get: { values[variable] ?? "" },
                                set: { values[variable] = $0 }
                            ))
                            .textFieldStyle(.plain)
                            .font(.system(size: 13.5))
                            .foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 12)
                            .frame(height: 36)
                            .background(RoundedRectangle(cornerRadius: 8).fill(theme.surfaceRaised))
                            .onSubmit { onConfirm(values) }
                        }
                    }
                }
            }
        }
    }
}
