// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SnippyCore
import SnippyDesign
import SwiftUI

/// Shows confirmation toasts at the top of the screen the pointer is on (DESIGN.md §6.4).
/// Toasts never take focus, so the user's current app keeps typing.
final class ToastCenter {

    private let preferences: Preferences
    private var panel: NSPanel?
    private var dismissWork: DispatchWorkItem?
    private var action: (() -> Void)?

    init(preferences: Preferences) {
        self.preferences = preferences
    }

    /// Shows a toast, replacing any visible one. Respects Settings → General → confirmation toasts.
    func show(_ content: ToastContent, action: (() -> Void)? = nil) {
        guard preferences.showToasts else { return }
        dismiss(animated: false)
        self.action = action

        let view = ToastView(content: content, onAction: action == nil ? nil : { [weak self] in
            self?.action?()
            self?.dismiss(animated: true)
        })
        .onHover { [weak self] hovering in
            hovering ? self?.cancelTimer() : self?.scheduleDismiss(after: 2)
        }
        .onTapGesture { [weak self] in self?.dismiss(animated: true) }
        .gesture(DragGesture(minimumDistance: 8).onEnded { [weak self] value in
            if value.translation.height < -12 { self?.dismiss(animated: true) }
        })

        let hosting = NSHostingView(rootView: view)
        hosting.frame.size = hosting.fittingSize

        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentView = hosting
        panel.setAccessibilityLabel(content.title)

        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        let size = hosting.fittingSize
        let finalOrigin = NSPoint(x: visible.midX - size.width / 2, y: visible.maxY - size.height - SnippySpacing.m)
        let reduceMotion = SnippyMotion.reduceMotion
        panel.setFrameOrigin(reduceMotion ? finalOrigin : NSPoint(x: finalOrigin.x, y: finalOrigin.y + 12))
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        self.panel = panel

        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.1 : 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrameOrigin(finalOrigin)
        }
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: content.title, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        scheduleDismiss(after: content.actionTitle == nil ? 2.5 : 6)
    }

    func dismiss(animated: Bool) {
        cancelTimer()
        guard let panel else { return }
        self.panel = nil
        action = nil
        guard animated else {
            panel.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.18
            panel.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated { panel.orderOut(nil) }
        })
    }

    private func scheduleDismiss(after seconds: TimeInterval) {
        cancelTimer()
        let work = DispatchWorkItem { [weak self] in self?.dismiss(animated: true) }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func cancelTimer() {
        dismissWork?.cancel()
        dismissWork = nil
    }
}
