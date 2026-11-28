// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

enum SettingsTab: String, CaseIterable {
    case general, capture, output, shortcuts, permissions, about

    var title: String {
        switch self {
        case .general: "General"
        case .capture: "Capture"
        case .output: "Output"
        case .shortcuts: "Shortcuts"
        case .permissions: "Permissions"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .capture: "camera.viewfinder"
        case .output: "tray.and.arrow.down"
        case .shortcuts: "command"
        case .permissions: "lock.shield"
        case .about: "info.circle"
        }
    }
}

/// Native preferences window: toolbar-style tabs, each hosting a SwiftUI form (DESIGN.md §6.7).
final class SettingsWindowController: NSWindowController {

    private unowned let environment: AppEnvironment
    private let tabController = NSTabViewController()

    init(environment: AppEnvironment) {
        self.environment = environment
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 400),
                              styleMask: [.titled, .closable],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .preference
        super.init(window: window)

        tabController.tabStyle = .toolbar
        tabController.transitionOptions = [.crossfade, .allowUserInteraction]
        for tab in SettingsTab.allCases {
            let hosting = NSHostingController(rootView: view(for: tab))
            hosting.sizingOptions = .preferredContentSize
            let item = NSTabViewItem(viewController: hosting)
            item.label = tab.title
            item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.title)
            item.identifier = tab.rawValue
            tabController.addTabViewItem(item)
        }
        window.contentViewController = tabController
        window.title = SettingsTab.general.title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(tab: SettingsTab?) {
        if let tab, let index = SettingsTab.allCases.firstIndex(of: tab) {
            tabController.selectedTabViewItemIndex = index
        }
        environment.permissions.refresh()
        environment.launchAtLogin.refresh()
        guard let window else { return }
        if !window.isVisible { window.center() }
        environment.activationPolicy.present(window)
    }

    @ViewBuilder
    private func view(for tab: SettingsTab) -> some View {
        switch tab {
        case .general: GeneralSettingsView(environment: environment)
        case .capture: CaptureSettingsView()
        case .output: OutputSettingsView()
        case .shortcuts: ShortcutsSettingsView(hotkeys: environment.hotkeys)
        case .permissions: PermissionsSettingsView(permissions: environment.permissions)
        case .about: AboutSettingsView()
        }
    }
}

/// Common frame for every settings pane so the window keeps a consistent width.
struct SettingsPane<Content: View>: View {
    let height: CGFloat
    /// Long panes scroll instead of making the window taller than small screens.
    var scrollable = false
    @ViewBuilder let content: Content

    init(height: CGFloat, scrollable: Bool = false, @ViewBuilder content: () -> Content) {
        self.height = height
        self.scrollable = scrollable
        self.content = content()
    }

    var body: some View {
        Form { content }
            .formStyle(.grouped)
            .scrollDisabled(!scrollable)
            .frame(width: 560, height: height)
    }
}
