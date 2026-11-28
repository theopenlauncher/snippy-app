// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SnippyCore

/// Switches between menu-bar-only (`.accessory`) and regular (`.regular`: Dock icon + main menu).
///
/// Snippy is regular while any of its windows is open (so editor windows get a real menu bar and
/// appear in ⌘-Tab) or when the user chose *Show in Dock*; otherwise it lives only in the menu bar.
final class ActivationPolicyController {

    private let preferences: Preferences
    private var trackedWindows: Set<ObjectIdentifier> = []
    private var observers: [ObjectIdentifier: NSObjectProtocol] = [:]

    init(preferences: Preferences) {
        self.preferences = preferences
    }

    /// Registers a window; the policy is recomputed when it closes.
    func track(_ window: NSWindow) {
        let id = ObjectIdentifier(window)
        guard !trackedWindows.contains(id) else { return }
        trackedWindows.insert(id)
        observers[id] = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.untrack(id) }
        }
        update()
    }

    private func untrack(_ id: ObjectIdentifier) {
        trackedWindows.remove(id)
        if let observer = observers.removeValue(forKey: id) {
            NotificationCenter.default.removeObserver(observer)
        }
        // Defer so the closing window is gone before we drop the Dock icon.
        DispatchQueue.main.async { [weak self] in self?.update() }
    }

    func update() {
        let desired: NSApplication.ActivationPolicy =
            (preferences.showInDock || !trackedWindows.isEmpty) ? .regular : .accessory
        if NSApp.activationPolicy() != desired {
            NSApp.setActivationPolicy(desired)
        }
    }

    /// Brings Snippy to the front, e.g. before showing a window from the menu bar or a hotkey.
    func activate() {
        NSApp.activate()
    }

    /// Tracks, shows and focuses a window.
    func present(_ window: NSWindow) {
        track(window)
        activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }
}
