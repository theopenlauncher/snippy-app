// SPDX-License-Identifier: GPL-3.0-or-later
//
// Debug-only: renders Snippy's SwiftUI surfaces offscreen to PNG files, in light and dark
// appearance, without needing Screen Recording permission. Used to review UI changes.
//
//   Snippy.app/Contents/MacOS/Snippy --render-snapshots /path/to/output

#if DEBUG
import AppKit
import SwiftUI

enum SnapshotRenderer {

    /// Returns the output directory when the app was launched to render snapshots.
    static var requestedDirectory: URL? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "--render-snapshots"), index + 1 < args.count else { return nil }
        return URL(fileURLWithPath: args[index + 1], isDirectory: true)
    }

    static func renderAll(environment: AppEnvironment, to directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let surfaces: [(String, AnyView)] = [
            ("settings-general", AnyView(GeneralSettingsView(environment: environment))),
            ("settings-capture", AnyView(CaptureSettingsView(permissions: environment.permissions))),
            ("settings-output", AnyView(OutputSettingsView())),
            ("settings-shortcuts", AnyView(ShortcutsSettingsView(hotkeys: environment.hotkeys))),
            ("settings-permissions", AnyView(PermissionsSettingsView(permissions: environment.permissions))),
            ("settings-about", AnyView(AboutSettingsView())),
            ("onboarding", AnyView(OnboardingWindowController.previewContent(environment: environment))),
            ("scroll-capture-controls", AnyView(ScrollCaptureControls.preview())),
        ]
        for (name, view) in surfaces {
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                render(view, appearance: NSAppearance(named: appearance)!,
                       to: directory.appendingPathComponent("\(name)-\(suffix).png"))
            }
        }
    }

    private static func render(_ view: AnyView, appearance: NSAppearance, to url: URL) {
        let hosting = NSHostingView(rootView: view)
        hosting.appearance = appearance
        let size = hosting.fittingSize
        hosting.frame = NSRect(origin: .zero, size: size)
        // An offscreen window gives AppKit-backed controls a real rendering context.
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        hosting.display()
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        window.close()
    }
}
#endif
