import SwiftUI
import AppKit
import ClipshelfCore

/// 3-step pure-black first-launch onboarding window implementing Section 9.
public struct OnboardingView: View {
    @ObservedObject public var coordinator: AppCoordinator
    @ObservedObject public var permissions: PermissionManager
    public let onFinish: () -> Void

    @State private var step: Int = 0
    @State private var stripOffset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let theme = ClipshelfTheme(colorScheme: .dark, increaseContrast: false)

    public init(coordinator: AppCoordinator, onFinish: @escaping () -> Void) {
        self.coordinator = coordinator
        self.permissions = coordinator.permissions
        self.onFinish = onFinish
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Step indicator
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { idx in
                    Capsule()
                        .fill(idx == step ? Color.white : Color.white.opacity(0.22))
                        .frame(width: idx == step ? 28 : 10, height: 4)
                }
            }
            .padding(.top, 22)

            Spacer(minLength: 16)

            Group {
                switch step {
                case 0: stepOneIntro
                case 1: stepTwoAccessibility
                default: stepThreeScreenshots
                }
            }
            .padding(.horizontal, 36)

            Spacer(minLength: 16)

            // Footer controls
            HStack {
                if step > 0 {
                    Button("Back") {
                        withAnimation { step -= 1 }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.textSecondary)
                } else {
                    Button("Skip setup") {
                        finish()
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.textSecondary)
                }

                Spacer()

                if step < 2 {
                    Button(action: { withAnimation { step += 1 } }) {
                        Text(step == 1 && !permissions.hasAccessibility ? "Skip for now" : "Continue")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 20)
                            .frame(height: 36)
                            .background(Capsule().fill(Color.white))
                    }
                    .buttonStyle(.plain)
                } else {
                    Button(action: finish) {
                        Text("Start using Clipshelf")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 20)
                            .frame(height: 36)
                            .background(Capsule().fill(Color.white))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 26)
        }
        .frame(width: 620, height: 440)
        .background(theme.panelBG)
        .preferredColorScheme(.dark)
        .onAppear {
            permissions.startPolling()
            if !reduceMotion {
                withAnimation(.linear(duration: 14).repeatForever(autoreverses: true)) {
                    stripOffset = -140
                }
            }
        }
        .onDisappear {
            permissions.stopPolling()
        }
    }

    // MARK: - Step 1: Intro + Animated Card Strip

    private var stepOneIntro: some View {
        VStack(spacing: 20) {
            Text("Everything you copy, ready in your notch")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)

            Text("Local-first visual history for text, links, colors, SVG, code, and screenshots. Press ⌃⌘V at the caret, hover the notch, or tap ⌃⌘0–9 to paste instantly.")
                .font(.system(size: 13.5))
                .foregroundStyle(theme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)

            // Animated showcase card strip
            GeometryReader { _ in
                HStack(spacing: 12) {
                    demoCard(title: "#3B82F6", subtitle: "Color", bg: Color(red: 0.23, green: 0.51, blue: 0.96))
                    demoCard(title: "func paste()", subtitle: "Xcode · Code", bg: theme.surfaceRaised)
                    demoCard(title: "apple.com", subtitle: "Safari · Link", bg: Color(red: 0.22, green: 0.35, blue: 0.56))
                    demoCard(title: "Screenshot.png", subtitle: "1803 × 2399", bg: Color(red: 0.23, green: 0.48, blue: 0.30))
                    demoCard(title: ";welcome", subtitle: "Inline Shortcut", bg: Color(red: 0.42, green: 0.28, blue: 0.56))
                }
                .offset(x: stripOffset)
            }
            .frame(height: 112)
            .clipped()
        }
    }

    private func demoCard(title: String, subtitle: String, bg: Color) -> some View {
        VStack(alignment: .leading) {
            Spacer()
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(Color.white.opacity(0.75))
        }
        .padding(12)
        .frame(width: 156, height: 104, alignment: .bottomLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(bg))
    }

    // MARK: - Step 2: Accessibility Permission (Live Polling)

    private var stepTwoAccessibility: some View {
        VStack(spacing: 18) {
            Image(systemName: permissions.hasAccessibility ? "checkmark.shield.fill" : "hand.raised.circle.fill")
                .font(.system(size: 46))
                .foregroundStyle(permissions.hasAccessibility ? .green : .accentColor)

            Text("Enable Accessibility")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.white)

            Text("Clipshelf needs Accessibility access to paste directly into your active app (⌘V), position Quick Paste at the text caret, and expand inline `;shortcuts`.")
                .font(.system(size: 13.5))
                .foregroundStyle(theme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)

            HStack(spacing: 12) {
                if permissions.hasAccessibility {
                    Label("Accessibility Granted", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 16)
                        .frame(height: 36)
                        .background(Capsule().fill(Color.green.opacity(0.18)))
                } else {
                    Button(action: { permissions.requestAccessibilityPrompt() }) {
                        Label("Open System Settings", systemImage: "arrow.up.forward.app")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .frame(height: 36)
                            .background(Capsule().fill(Color.accentColor))
                    }
                    .buttonStyle(.plain)

                    Button(action: { permissions.refresh() }) {
                        Label("Check Again", systemImage: "arrow.clockwise")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .frame(height: 36)
                            .background(Capsule().fill(theme.surfaceRaised))
                    }
                    .buttonStyle(.plain)
                }
            }

            Text(permissions.hasAccessibility
                 ? "You're all set."
                 : "Updates automatically once enabled. If Clipshelf is already toggled on from an older build, remove it (−) and re-add /Applications/Clipshelf.app (+).")
                .font(.system(size: 11.5))
                .foregroundStyle(theme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
        }
    }

    // MARK: - Step 3: Screen Recording & Screenshot Folder

    private var stepThreeScreenshots: some View {
        VStack(spacing: 18) {
            Image(systemName: "camera.viewfinder")
                .font(.system(size: 46))
                .foregroundStyle(.white)

            Text("Screenshots & Text Capture (Optional)")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.white)

            Text("Clipshelf watches your macOS screenshot folder so every ⇧⌘4 capture becomes searchable via Vision OCR within seconds. Grant Screen Recording for interactive region OCR.")
                .font(.system(size: 13.5))
                .foregroundStyle(theme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)

            HStack(spacing: 12) {
                Button(action: { permissions.requestScreenRecording() }) {
                    Label(
                        permissions.hasScreenRecording ? "Screen Recording Granted" : "Grant Screen Recording",
                        systemImage: permissions.hasScreenRecording ? "checkmark.circle.fill" : "record.circle"
                    )
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(permissions.hasScreenRecording ? .green : .white)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Capsule().fill(theme.surfaceRaised))
                }
                .buttonStyle(.plain)

                if !permissions.hasScreenRecording {
                    Button(action: { permissions.relaunchApp() }) {
                        Label("Relaunch to Apply", systemImage: "arrow.clockwise.circle")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .frame(height: 34)
                            .background(Capsule().fill(Color.accentColor.opacity(0.85)))
                    }
                    .buttonStyle(.plain)
                }

                Button(action: chooseScreenshotFolder) {
                    Label("Screenshot Folder", systemImage: "folder")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .background(Capsule().fill(theme.surfaceRaised))
                }
                .buttonStyle(.plain)
            }

            if !permissions.hasScreenRecording {
                Text("macOS requires relaunching Clipshelf after enabling Screen Recording before the granted status appears.")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            }

            Text("Watching: \(coordinator.settings.resolvedScreenshotFolder().path)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private func chooseScreenshotFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            coordinator.settings.customScreenshotFolder = url.path
            coordinator.screenshotWatcher.restart()
        }
    }

    private func finish() {
        coordinator.settings.hasCompletedOnboarding = true
        coordinator.syncInlineShortcutService()
        onFinish()
    }
}

@MainActor
public final class OnboardingWindowController {
    private var window: NSWindow?

    public func show(coordinator: AppCoordinator) {
        if window == nil {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 620, height: 440),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            win.titleVisibility = .hidden
            win.titlebarAppearsTransparent = true
            win.backgroundColor = .black
            win.isReleasedWhenClosed = false
            win.center()
            win.contentView = NSHostingView(rootView: OnboardingView(coordinator: coordinator) { [weak self] in
                self?.close()
            })
            self.window = win
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func close() {
        window?.close()
    }
}
