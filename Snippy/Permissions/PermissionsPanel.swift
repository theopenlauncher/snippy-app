// SPDX-License-Identifier: GPL-3.0-or-later

import SnippyDesign
import SwiftUI

/// Live permission status with fix-it actions. Shared by onboarding and Settings → Permissions.
struct PermissionsPanel: View {

    let permissions: PermissionsService

    var body: some View {
        VStack(alignment: .leading, spacing: SnippySpacing.l) {
            screenRecordingRow
            Divider()
            accessibilityRow
            if !permissions.isInstalledInApplicationsFolder {
                Divider()
                locationWarning
            }
        }
        .onAppear { permissions.beginPolling() }
        .onDisappear { permissions.endPolling() }
    }

    private var screenRecordingRow: some View {
        VStack(alignment: .leading, spacing: SnippySpacing.s) {
            HStack(alignment: .firstTextBaseline) {
                Label("Screen Recording", systemImage: "rectangle.dashed.badge.record")
                    .font(SnippyFont.headline)
                Spacer()
                if permissions.screenRecordingGranted {
                    StatusBadge(.good, "Allowed")
                } else {
                    StatusBadge(.bad, "Not allowed")
                }
            }
            HelpText("Required. Snippy uses it to capture what's on your screen. Screenshots stay on your Mac.")

            if !permissions.screenRecordingGranted {
                HStack(spacing: SnippySpacing.s) {
                    Button(permissions.screenRecordingRequested ? "Open System Settings" : "Allow Screen Recording…") {
                        if permissions.screenRecordingRequested {
                            SystemSettingsLink.screenRecording.open()
                        } else {
                            permissions.requestScreenRecording()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    if permissions.screenRecordingRequested {
                        Button("Relaunch Snippy") { SingleInstance.relaunch() }
                            .help("Only needed if Snippy is already on in System Settings but still shows Not allowed here.")
                    }
                }
                HelpText(permissions.screenRecordingRequested
                         ? "Turn on Snippy in System Settings → Privacy & Security → Screen & System Audio Recording. Snippy notices as soon as you do. If it's on and this still says Not allowed, relaunch Snippy."
                         : "macOS will ask you to confirm in System Settings. Snippy notices the moment you allow it.")
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var accessibilityRow: some View {
        VStack(alignment: .leading, spacing: SnippySpacing.s) {
            HStack(alignment: .firstTextBaseline) {
                Label("Accessibility", systemImage: "accessibility")
                    .font(SnippyFont.headline)
                Spacer()
                if permissions.accessibilityGranted {
                    StatusBadge(.good, "Allowed")
                } else {
                    StatusBadge(.neutral, "Optional")
                }
            }
            HelpText("Lets scrolling capture scroll for you. Without it, you scroll and Snippy follows along.")
            if !permissions.accessibilityGranted {
                Button("Allow Accessibility…") {
                    permissions.requestAccessibility()
                    SystemSettingsLink.accessibility.open()
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var locationWarning: some View {
        VStack(alignment: .leading, spacing: SnippySpacing.s) {
            HStack(alignment: .firstTextBaseline) {
                Label("App location", systemImage: "folder")
                    .font(SnippyFont.headline)
                Spacer()
                StatusBadge(.attention, "Not in Applications")
            }
            HelpText("Snippy is running from \(permissions.appLocationDescription). macOS ties permissions and login items to this copy. Move Snippy to your Applications folder and open it from there so permissions don't reset.")
        }
    }
}
