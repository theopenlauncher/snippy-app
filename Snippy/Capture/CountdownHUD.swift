// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SnippyDesign
import SwiftUI

/// The on-screen countdown for delayed captures, shown after the area or window has been chosen.
/// It never takes focus, so menus and hover states in the app being captured stay open. Click it
/// (or run Delayed Capture again) to cancel.
final class CountdownHUD {

    private var panel: NSPanel?
    private var task: Task<Void, Never>?
    private let model = CountdownModel()
    private var onCancel: (() -> Void)?

    var isRunning: Bool { task != nil }

    /// Counts down `seconds`, hides itself, then calls `completion`. Not called if cancelled;
    /// `onCancel` is called instead when the user clicks the HUD.
    func start(seconds: Int, onCancel: (() -> Void)? = nil, completion: @escaping () -> Void) {
        cancel()
        self.onCancel = onCancel
        model.remaining = seconds
        let hosting = NSHostingView(rootView: CountdownView(model: model) { [weak self] in self?.userCancelled() })
        let size = CGSize(width: 132, height: 132)
        hosting.frame = CGRect(origin: .zero, size: size)

        let panel = NSPanel(contentRect: hosting.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentView = hosting
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        // Bottom centre, out of the way of most content.
        panel.setFrameOrigin(CGPoint(x: visible.midX - size.width / 2, y: visible.minY + 80))
        panel.orderFrontRegardless()
        self.panel = panel

        task = Task { [weak self] in
            for remaining in stride(from: seconds, to: 0, by: -1) {
                self?.model.remaining = remaining
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            guard let self else { return }
            self.task = nil
            self.onCancel = nil
            self.hidePanel()
            // Give the window server a frame to remove the HUD before the screen is captured.
            try? await Task.sleep(for: .milliseconds(80))
            completion()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        onCancel = nil
        hidePanel()
    }

    private func userCancelled() {
        let handler = onCancel
        cancel()
        handler?()
    }

    private func hidePanel() {
        panel?.orderOut(nil)
        panel = nil
    }
}

@Observable
private final class CountdownModel {
    var remaining = 0
}

private struct CountdownView: View {
    let model: CountdownModel
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: SnippySpacing.xxs) {
            Text("\(model.remaining)")
                .font(.system(size: 56, weight: .semibold, design: .rounded).monospacedDigit())
                .contentTransition(.numericText(countsDown: true))
                .animation(SnippyMotion.respecting(SnippyMotion.quick), value: model.remaining)
            Text("Click to cancel")
                .font(SnippyFont.caption)
                .foregroundStyle(.white.opacity(0.7))
        }
        .foregroundStyle(.white)
        .frame(width: 132, height: 132)
        .background(HUDMaterial())
        .background(Color.black.opacity(0.35))
        .clipShape(RoundedRectangle(cornerRadius: SnippyRadius.hud * 2, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture(perform: onCancel)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Capturing in \(model.remaining) seconds")
        .accessibilityAddTraits(.updatesFrequently)
    }
}
