// SPDX-License-Identifier: GPL-3.0-or-later

import SnippyCore
import SnippyDesign
import SwiftUI

struct GeneralSettingsView: View {

    let environment: AppEnvironment

    @AppStorage(PreferenceKey.showInDock) private var showInDock = false
    @AppStorage(PreferenceKey.showToasts) private var showToasts = true

    var body: some View {
        let launch = environment.launchAtLogin
        SettingsPane(height: 285) {
            Section("Startup") {
                Toggle("Open Snippy at login", isOn: Binding(
                    get: { launch.isEnabled || launch.requiresApproval },
                    set: { launch.setEnabled($0) }))
                if launch.requiresApproval {
                    HStack {
                        HelpText("macOS needs you to allow Snippy in Login Items.")
                        Spacer()
                        Button("Open Login Items…") { launch.openLoginItemsSettings() }
                    }
                }
                if let error = launch.lastError {
                    Text(error).font(SnippyFont.callout).foregroundStyle(SnippyColor.danger)
                }
            }

            Section("Appearance") {
                VStack(alignment: .leading, spacing: SnippySpacing.xs) {
                    Toggle("Show Snippy in the Dock", isOn: $showInDock)
                        .onChange(of: showInDock) { environment.activationPolicy.update() }
                    HelpText("Snippy always lives in the menu bar. It also appears in the Dock while one of its windows is open.")
                }
                VStack(alignment: .leading, spacing: SnippySpacing.xs) {
                    Toggle("Show confirmation messages", isOn: $showToasts)
                    HelpText("A short message at the top of the screen after copying or saving.")
                }
            }
        }
    }
}
