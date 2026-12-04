// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SnippyDesign
import SwiftUI

struct ShortcutsSettingsView: View {
    let hotkeys: HotkeyCenter

    var body: some View {
        SettingsPane(height: 565) {
            Section("Global shortcuts") {
                ForEach(HotkeyAction.allCases) { action in
                    LabeledContent {
                        ShortcutRecorder(action: action, hotkeys: hotkeys)
                    } label: {
                        Label(action.title, systemImage: action.symbol)
                    }
                }
                HelpText("Shortcuts work from any app. They're also shown in the menu-bar menu.")
            }

            Section("Using ⇧⌘3, ⇧⌘4 or ⇧⌘5") {
                HelpText("macOS reserves these for its own Screenshot app. To give one to Snippy, turn it off in System Settings → Keyboard → Keyboard Shortcuts → Screenshots, then record it here.")
                Button("Open Keyboard Settings…") { SystemSettingsLink.keyboardShortcuts.open() }
            }
        }
    }
}

struct PermissionsSettingsView: View {
    let permissions: PermissionsService

    var body: some View {
        SettingsPane(height: 300) {
            Section {
                PermissionsPanel(permissions: permissions)
                    .padding(.vertical, SnippySpacing.xs)
            } footer: {
                HelpText("Snippy works entirely on your Mac. It has no accounts, sends no analytics and never uploads screenshots.")
            }
        }
    }
}

struct AboutSettingsView: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "Version \(short) (\(build))"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: SnippySpacing.m) {
                BrandMark().frame(width: 64, height: 64)
                Text("Snippy").font(.title.weight(.semibold))
                Text(version).font(SnippyFont.callout).foregroundStyle(SnippyColor.textSecondary).textSelection(.enabled)
                Text("A free and open-source screenshot tool for macOS.")
                    .font(SnippyFont.body)
                Text("Distributed under the GNU General Public License v3.0.\nNo telemetry, no accounts, no paid features.")
                    .multilineTextAlignment(.center)
                    .font(SnippyFont.callout)
                    .foregroundStyle(SnippyColor.textSecondary)
            }
            .padding(SnippySpacing.xxl)
            .frame(maxWidth: .infinity)
        }
        .settingsPaneFrame(height: 300)
    }
}
