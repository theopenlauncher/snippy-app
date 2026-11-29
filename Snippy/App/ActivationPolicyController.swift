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
    ///
    /// Since macOS 14, `NSApp.activate()` is *cooperative*: only a request, which the system
    /// turns down while another app is active and hasn't yielded. That is always the case after a
    /// capture: it was started by a global hotkey or the menu bar, and the selection overlay never
    /// activates Snippy (D10). So the request was refused and the capture window opened without
    /// focus, behind the app that had just been captured. Snippy only calls this in direct response
    /// to the user, so when the polite request fails it takes focus.
    func activate() {
        NSApp.activate()
        if !NSApp.isActive {
            (NSApp as LegacyActivating).activate(ignoringOtherApps: true)
        }
    }

    /// Tracks, shows and focuses a window.
    func present(_ window: NSWindow) {
        track(window)
        activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        // `track` may have just switched Snippy from `.accessory` to `.regular`, and the window
        // server often ignores activation in that same turn of the run loop. Check again on the
        // next one and take focus if it didn't stick.
        DispatchQueue.main.async { [weak window] in
            guard let window, window.isVisible else { return }
            guard !NSApp.isActive || !window.isKeyWindow else { return }
            (NSApp as LegacyActivating).activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
    }
}

/// `activate(ignoringOtherApps:)` is deprecated since macOS 14 in favour of cooperative
/// activation, but it is still the only way for a menu-bar app to take focus from the frontmost
/// app when the user asked for a Snippy window. Calling it through this protocol keeps the
/// deliberate use from showing up as a build warning.
private protocol LegacyActivating {
    func activate(ignoringOtherApps flag: Bool)
}

extension NSApplication: LegacyActivating {}
