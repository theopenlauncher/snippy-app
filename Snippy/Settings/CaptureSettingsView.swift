// SPDX-License-Identifier: GPL-3.0-or-later

import SnippyCore
import SnippyDesign
import SwiftUI

struct CaptureSettingsView: View {

    @AppStorage(PreferenceKey.afterCaptureShow) private var show = true
    @AppStorage(PreferenceKey.afterCaptureCopy) private var copy = false
    @AppStorage(PreferenceKey.afterCaptureSave) private var save = false
    @AppStorage(PreferenceKey.includePointer) private var includePointer = false

    var body: some View {
        SettingsPane(height: 320) {
            Section {
                Toggle("Open in a Snippy window", isOn: $show)
                Toggle("Copy to the clipboard", isOn: $copy)
                VStack(alignment: .leading, spacing: SnippySpacing.xs) {
                    Toggle("Save to the screenshots folder", isOn: $save)
                    HelpText("Uses the folder, file name and format from the Output tab.")
                }
            } header: {
                Text("After capturing")
            } footer: {
                if !show && !copy && !save {
                    HelpText("Nothing is selected, so Snippy will open captures in a window.")
                }
            }

            Section("Fullscreen capture") {
                VStack(alignment: .leading, spacing: SnippySpacing.xs) {
                    Toggle("Include the mouse pointer", isOn: $includePointer)
                    HelpText("Fullscreen capture takes the display your pointer is on.")
                }
            }
        }
    }
}
