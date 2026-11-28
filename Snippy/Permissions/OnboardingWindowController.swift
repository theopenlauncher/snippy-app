// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SnippyCore
import SnippyDesign
import SwiftUI

/// First-run and "permission missing" window.
final class OnboardingWindowController: NSWindowController, NSWindowDelegate {

    private unowned let environment: AppEnvironment

    init(environment: AppEnvironment) {
        self.environment = environment
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 460),
                              styleMask: [.titled, .closable, .fullSizeContentView],
                              backing: .buffered, defer: true)
        window.title = "Welcome to Snippy"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        super.init(window: window)
        window.delegate = self
        let root = OnboardingView(environment: environment) { [weak self] in self?.finish() }
        let hosting = NSHostingController(rootView: root)
        hosting.sizingOptions = .preferredContentSize
        window.contentViewController = hosting
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show() {
        environment.permissions.refresh()
        window?.center()
        environment.activationPolicy.present(window!)
    }

    /// The window's content, for offscreen snapshot rendering.
    static func previewContent(environment: AppEnvironment) -> some View {
        OnboardingView(environment: environment, onDone: {})
    }

    private func finish() {
        environment.preferences.hasCompletedOnboarding = true
        close()
    }

    func windowWillClose(_ notification: Notification) {
        environment.preferences.hasCompletedOnboarding = true
    }
}

private struct OnboardingView: View {

    let environment: AppEnvironment
    let onDone: () -> Void

    var body: some View {
        let permissions = environment.permissions
        VStack(alignment: .leading, spacing: SnippySpacing.xl) {
            HStack(spacing: SnippySpacing.l) {
                BrandMark()
                    .frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: SnippySpacing.xs) {
                    Text("Set up Snippy").font(.title2.weight(.semibold))
                    Text("Snippy lives in your menu bar. One permission and you're ready to capture.")
                        .font(SnippyFont.callout)
                        .foregroundStyle(SnippyColor.textSecondary)
                }
            }

            PermissionsPanel(permissions: permissions)
                .padding(SnippySpacing.l)
                .background(RoundedRectangle(cornerRadius: SnippyRadius.panel, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: SnippyRadius.panel, style: .continuous)
                    .strokeBorder(SnippyColor.separator))

            if let combo = environment.hotkeys.combo(for: .captureFullscreen) {
                HStack(spacing: SnippySpacing.s) {
                    Text("Capture your screen with")
                    KeyComboView(parts: environment.hotkeys.displayParts(for: combo))
                    Text("or from the menu-bar icon.")
                }
                .font(SnippyFont.callout)
                .foregroundStyle(SnippyColor.textSecondary)
            }

            HStack {
                Button("Settings…") { environment.showSettings() }
                Spacer()
                Button(permissions.screenRecordingGranted ? "Done" : "Finish Later", action: onDone)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(SnippySpacing.xl)
        .padding(.top, SnippySpacing.s)
        .frame(width: 520)
    }
}

/// Interim brand mark: the menu-bar glyph on an accent tile. Replaced when brand work lands.
struct BrandMark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LinearGradient(colors: [SnippyColor.accent, SnippyColor.accent.opacity(0.78)],
                                     startPoint: .top, endPoint: .bottom))
            Canvas { context, size in
                context.withCGContext { cg in
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
                    let rect = CGRect(origin: .zero, size: size).insetBy(dx: size.width * 0.2, dy: size.height * 0.2)
                    BrandGlyph.draw(in: rect, color: .white)
                    NSGraphicsContext.restoreGraphicsState()
                }
            }
        }
        .accessibilityHidden(true)
    }
}
