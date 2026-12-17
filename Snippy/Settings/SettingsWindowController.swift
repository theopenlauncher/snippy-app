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
                              styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .preference
        super.init(window: window)

        tabController.tabStyle = .toolbar
        tabController.transitionOptions = [.crossfade, .allowUserInteraction]
        for tab in SettingsTab.allCases {
            let hosting = NSHostingController(rootView: view(for: tab))
            // Width is fixed; height follows each pane's ideal height but the user can resize it,
            // and the pane scrolls whatever doesn't fit.
            hosting.sizingOptions = [.preferredContentSize, .minSize, .maxSize]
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
        environment.updates.refresh()
        guard let window else { return }
        if !window.isVisible { window.center() }
        environment.activationPolicy.present(window)
    }

    @ViewBuilder
    private func view(for tab: SettingsTab) -> some View {
        switch tab {
        case .general: GeneralSettingsView(environment: environment)
        case .capture: CaptureSettingsView(permissions: environment.permissions)
        case .output: OutputSettingsView()
        case .shortcuts: ShortcutsSettingsView(hotkeys: environment.hotkeys)
        case .permissions: PermissionsSettingsView(permissions: environment.permissions)
        case .about: AboutSettingsView()
        }
    }
}

/// Common frame for every settings pane so the window keeps a consistent width.
/// Every pane scrolls when its content is taller than the window, so nothing is ever cut off.
struct SettingsPane<Content: View>: View {
    /// The height the pane opens at when the screen has room for it. On macOS 15 and later the
    /// pane measures its content instead, so this is only the starting guess there.
    let height: CGFloat
    @ViewBuilder let content: Content

    /// The form's full content height, once SwiftUI reports it (macOS 15+).
    @State private var measuredHeight: CGFloat?

    init(height: CGFloat, @ViewBuilder content: () -> Content) {
        self.height = height
        self.content = content()
    }

    var body: some View {
        let form = Form { content }.formStyle(.grouped)
        if #available(macOS 15.0, *) {
            form
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    (geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom).rounded(.up)
                } action: { _, newHeight in
                    measuredHeight = newHeight
                }
                .settingsPaneFrame(height: measuredHeight ?? height)
        } else {
            form.settingsPaneFrame(height: height)
        }
    }
}

enum SettingsLayout {
    static let width: CGFloat = 560
    static let minHeight: CGFloat = 200
    /// Room left for the title bar, the toolbar tabs and a margin above the Dock.
    private static let windowChrome: CGFloat = 120

    /// `ideal` limited to what fits on the screen the window is (or will be) on.
    static func fittedHeight(_ ideal: CGFloat) -> CGFloat {
        let screen = NSApp.keyWindow?.screen ?? NSScreen.main
        guard let available = screen?.visibleFrame.height else { return ideal }
        return max(minHeight, min(ideal, available - windowChrome))
    }
}

extension View {
    /// Fixed width; opens at `height` (or less on a small screen) and can be resized down to
    /// `SettingsLayout.minHeight` or up without limit.
    func settingsPaneFrame(height: CGFloat) -> some View {
        frame(width: SettingsLayout.width)
            .frame(minHeight: SettingsLayout.minHeight,
                   idealHeight: SettingsLayout.fittedHeight(height),
                   maxHeight: .infinity)
    }
}
