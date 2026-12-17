// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SnippyCore
import SnippyDesign

/// The menu-bar icon and its menu — Snippy's primary entry point (FEATURES I1).
final class StatusItemController: NSObject, NSMenuDelegate {

    private unowned let environment: AppEnvironment
    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private var pulseTask: Task<Void, Never>?

    init(environment: AppEnvironment) {
        self.environment = environment
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        statusItem.button?.image = BrandGlyph.menuBarImage()
        statusItem.button?.setAccessibilityLabel("Snippy")
        statusItem.button?.toolTip = "Snippy"
        statusItem.behavior = []
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        environment.permissions.refresh()

        if !environment.permissions.screenRecordingGranted {
            let warning = NSMenuItem(title: "Allow Screen Recording…", action: #selector(showPermissions), keyEquivalent: "")
            warning.target = self
            warning.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Warning")
            menu.addItem(warning)
            menu.addItem(.separator())
        }

        for action in HotkeyAction.allCases {
            if [.captureActiveWindow, .captureScrolling, .recognizeText].contains(action) { menu.addItem(.separator()) }
            let item = NSMenuItem(title: menuTitle(for: action), action: #selector(runAction(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = action.rawValue
            item.image = NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil)
            applyShortcut(environment.hotkeys.combo(for: action), to: item)
            menu.addItem(item)
            if action == .captureDelayed { menu.addItem(delaySubmenuItem()) }
        }

        menu.addItem(.separator())
        menu.addItem(makeItem("Settings…", #selector(showSettings), key: ","))
        menu.addItem(makeItem("About Snippy", #selector(showAbout)))
        let updates = environment.updates
        let updateTitle = updates.pendingVersion.map { "Update to Snippy \($0)…" } ?? "Check for Updates…"
        let updateItem = makeItem(updateTitle, #selector(checkForUpdates))
        updateItem.isEnabled = updates.canCheck
        if updates.pendingVersion != nil {
            updateItem.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: "Update available")
        }
        menu.addItem(updateItem)
        menu.addItem(.separator())
        menu.addItem(makeItem("Quit Snippy", #selector(quit), key: "q"))
    }

    private func menuTitle(for action: HotkeyAction) -> String {
        switch action {
        case .captureDelayed: "\(action.menuTitle) (\(environment.preferences.captureDelaySeconds) s)"
        case .captureFullscreen where environment.preferences.combineAllDisplays: "Capture All Displays"
        default: action.menuTitle
        }
    }

    /// "Delay ▸ 3 / 5 / 10 seconds": picks the delay used by Delayed Capture.
    private func delaySubmenuItem() -> NSMenuItem {
        let parent = NSMenuItem(title: "Delay", action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: "Delay")
        let current = environment.preferences.captureDelaySeconds
        for seconds in CaptureDelay.options {
            let item = NSMenuItem(title: "\(seconds) seconds", action: #selector(setDelay(_:)), keyEquivalent: "")
            item.target = self
            item.tag = seconds
            item.state = seconds == current ? .on : .off
            submenu.addItem(item)
        }
        parent.submenu = submenu
        return parent
    }

    @objc private func setDelay(_ sender: NSMenuItem) {
        environment.preferences.defaults.set(sender.tag, forKey: PreferenceKey.captureDelay)
    }

    private func makeItem(_ title: String, _ selector: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        item.target = self
        return item
    }

    /// Shows the global shortcut beside the item. Only character keys can be expressed as menu key
    /// equivalents; others simply aren't shown.
    private func applyShortcut(_ combo: KeyCombo?, to item: NSMenuItem) {
        guard let combo else { return }
        let key = KeyCodes.specialKeyName(combo.keyCode) == nil ? KeyboardLayout.character(for: combo.keyCode) : nil
        guard let key, !key.isEmpty else { return }
        item.keyEquivalent = key.lowercased()
        item.keyEquivalentModifierMask = NSEvent.ModifierFlags(rawValue: combo.modifiers.cocoaFlags)
    }

    // MARK: - Actions

    @objc private func runAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let action = HotkeyAction(rawValue: raw) else { return }
        // Let the menu finish closing so it isn't in the screenshot.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.environment.perform(action)
        }
    }

    @objc private func showPermissions() { environment.showOnboarding() }
    @objc private func showSettings() { environment.showSettings() }
    @objc private func showAbout() { environment.showAbout() }
    @objc private func checkForUpdates() { environment.checkForUpdates() }
    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: - Feedback

    /// Briefly pulses the glyph's centre dot after a capture, copy or save (DESIGN.md §8).
    func pulse() {
        guard !SnippyMotion.reduceMotion, let button = statusItem.button else { return }
        pulseTask?.cancel()
        let frames = 14
        let frameDuration = SnippyMotion.emphasisDuration / Double(frames)
        pulseTask = Task {
            for frame in 1...frames {
                try? await Task.sleep(for: .seconds(frameDuration))
                if Task.isCancelled { return }
                // Dot scale 1 → 1.9 → 1 along a sine bump.
                let t = Double(frame) / Double(frames)
                button.image = BrandGlyph.menuBarImage(dotScale: 1 + 0.9 * sin(t * .pi))
            }
            button.image = BrandGlyph.menuBarImage()
        }
    }
}
