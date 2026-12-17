// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit

/// Responder-chain actions implemented by capture/editor windows. Declared here so menu items can
/// target the first responder without knowing the concrete window type.
@objc protocol CaptureDocumentActions {
    func copyImage(_ sender: Any?)
    func saveImage(_ sender: Any?)
    func saveImageAs(_ sender: Any?)
    func zoomIn(_ sender: Any?)
    func zoomOut(_ sender: Any?)
    func zoomToActualSize(_ sender: Any?)
    func zoomToFit(_ sender: Any?)
}

/// Builds the main menu shown while Snippy is a regular app (any window open, or Dock icon on).
final class MainMenuController: NSObject, NSMenuItemValidation {

    let menu = NSMenu()
    private unowned let environment: AppEnvironment

    init(environment: AppEnvironment) {
        self.environment = environment
        super.init()
        build()
    }

    private func build() {
        menu.addItem(submenu(appMenu()))
        menu.addItem(submenu(fileMenu()))
        menu.addItem(submenu(editMenu()))
        menu.addItem(submenu(viewMenu()))
        let window = windowMenu()
        menu.addItem(submenu(window))
        NSApp.windowsMenu = window
        let help = helpMenu()
        menu.addItem(submenu(help))
        NSApp.helpMenu = help
    }

    private func submenu(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    private func item(_ title: String, _ action: Selector?, _ key: String = "",
                      _ modifiers: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = target
        return item
    }

    private func appMenu() -> NSMenu {
        let menu = NSMenu(title: "Snippy")
        menu.addItem(item("About Snippy", #selector(showAbout), target: self))
        menu.addItem(item("Check for Updates…", #selector(checkForUpdates), target: self))
        menu.addItem(.separator())
        menu.addItem(item("Settings…", #selector(showSettings), ",", target: self))
        menu.addItem(.separator())
        let services = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu(title: "Services")
        services.submenu = servicesMenu
        NSApp.servicesMenu = servicesMenu
        menu.addItem(services)
        menu.addItem(.separator())
        menu.addItem(item("Hide Snippy", #selector(NSApplication.hide(_:)), "h"))
        menu.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        menu.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Quit Snippy", #selector(NSApplication.terminate(_:)), "q"))
        return menu
    }

    private func fileMenu() -> NSMenu {
        let menu = NSMenu(title: "File")
        for action in HotkeyAction.allCases {
            if action == .recognizeText { menu.addItem(.separator()) }
            let entry = item(action.menuTitle, #selector(runCaptureAction(_:)), target: self)
            entry.representedObject = action.rawValue
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        menu.addItem(item("Copy Image", #selector(CaptureDocumentActions.copyImage(_:)), "c", [.command, .shift]))
        menu.addItem(item("Save Image", #selector(CaptureDocumentActions.saveImage(_:)), "s"))
        menu.addItem(item("Save Image As…", #selector(CaptureDocumentActions.saveImageAs(_:)), "s", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Close", #selector(NSWindow.performClose(_:)), "w"))
        return menu
    }

    private func editMenu() -> NSMenu {
        // Standard items so text fields (e.g. the filename template) support editing shortcuts.
        let menu = NSMenu(title: "Edit")
        menu.addItem(item("Undo", Selector(("undo:")), "z"))
        menu.addItem(item("Redo", Selector(("redo:")), "z", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Cut", #selector(NSText.cut(_:)), "x"))
        menu.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        menu.addItem(item("Paste", #selector(NSText.paste(_:)), "v"))
        menu.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))
        return menu
    }

    private func viewMenu() -> NSMenu {
        let menu = NSMenu(title: "View")
        menu.addItem(item("Zoom In", #selector(CaptureDocumentActions.zoomIn(_:)), "+"))
        menu.addItem(item("Zoom Out", #selector(CaptureDocumentActions.zoomOut(_:)), "-"))
        menu.addItem(item("Actual Size", #selector(CaptureDocumentActions.zoomToActualSize(_:)), "0"))
        menu.addItem(item("Zoom to Fit", #selector(CaptureDocumentActions.zoomToFit(_:)), "1"))
        menu.addItem(.separator())
        menu.addItem(item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]))
        return menu
    }

    private func windowMenu() -> NSMenu {
        let menu = NSMenu(title: "Window")
        menu.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        menu.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))))
        return menu
    }

    private func helpMenu() -> NSMenu {
        let menu = NSMenu(title: "Help")
        menu.addItem(item("Permissions & Setup…", #selector(showOnboarding), target: self))
        menu.addItem(item("Keyboard Shortcuts…", #selector(showShortcuts), target: self))
        return menu
    }

    // MARK: - Actions

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.action == #selector(checkForUpdates) ? environment.updates.canCheck : true
    }

    @objc private func showAbout() { environment.showAbout() }
    @objc private func checkForUpdates() { environment.checkForUpdates() }
    @objc private func showSettings() { environment.showSettings() }
    @objc private func showShortcuts() { environment.showSettings(tab: .shortcuts) }
    @objc private func showOnboarding() { environment.showOnboarding() }
    @objc private func runCaptureAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let action = HotkeyAction(rawValue: raw) else { return }
        environment.perform(action)
    }
}
