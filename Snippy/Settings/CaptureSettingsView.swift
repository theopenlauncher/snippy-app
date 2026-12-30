// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SnippyCore
import SnippyDesign
import SwiftUI

struct CaptureSettingsView: View {

    @AppStorage(PreferenceKey.afterCaptureShow) private var show = true
    @AppStorage(PreferenceKey.afterCaptureCopy) private var copy = false
    @AppStorage(PreferenceKey.afterCaptureSave) private var save = false
    @AppStorage(PreferenceKey.areaShowsThumbnail) private var showThumbnail = false
    @AppStorage(PreferenceKey.thumbnailAutoHide) private var thumbnailAutoHide = ThumbnailAutoHide.defaultSeconds

    @AppStorage(PreferenceKey.overlayShowsLens) private var showLens = true
    @AppStorage(PreferenceKey.overlayShowsHints) private var showHints = true
    @AppStorage(PreferenceKey.overlaySnapsToWindows) private var snapToWindows = true

    @AppStorage(PreferenceKey.windowBackground) private var windowBackground = WindowBackground.wallpaper
    @AppStorage(PreferenceKey.windowBackgroundColor) private var windowColorHex = PreferenceDefaults.defaultWindowBackgroundColor.hex

    @AppStorage(PreferenceKey.pointerMode) private var pointerMode = PointerMode.never
    @AppStorage(PreferenceKey.captureDelay) private var delay = CaptureDelay.defaultSeconds
    @AppStorage(PreferenceKey.combineAllDisplays) private var combineAllDisplays = false

    @AppStorage(PreferenceKey.scrollCaptureAutomatic) private var scrollAutomatically = true
    @AppStorage(PreferenceKey.scrollCaptureMaxHeight) private var scrollMaxPixels = ScrollCaptureLimit.defaultPixels

    let permissions: PermissionsService

    var body: some View {
        SettingsPane(height: 700) {
            Section {
                Toggle("Open in a Snippy window", isOn: $show)
                if show {
                    VStack(alignment: .leading, spacing: SnippySpacing.xs) {
                        Toggle("Show a thumbnail instead after an area capture", isOn: $showThumbnail)
                            .padding(.leading, SnippySpacing.l)
                        HelpText("A small preview in the corner with Copy, Save and Open. Drag it into any app to drop the image.")
                            .padding(.leading, SnippySpacing.l)
                    }
                    if showThumbnail {
                        Picker("Hide the thumbnail", selection: $thumbnailAutoHide) {
                            ForEach(ThumbnailAutoHide.options, id: \.self) { Text(ThumbnailAutoHide.title($0)).tag($0) }
                        }
                        .padding(.leading, SnippySpacing.l)
                    }
                }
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

            Section("Area selection") {
                Toggle("Show the magnifier (L)", isOn: $showLens)
                Toggle("Snap to window edges", isOn: $snapToWindows)
                VStack(alignment: .leading, spacing: SnippySpacing.xs) {
                    Toggle("Show key hints at the bottom of the screen", isOn: $showHints)
                    HelpText("Space picks a window, ⇧ keeps a square, Z zooms 10×, arrows or WASD nudge by a pixel, holding ⌘ slows the pointer and Esc cancels.")
                }
            }

            Section("Window capture") {
                Picker("Background", selection: $windowBackground) {
                    ForEach(WindowBackground.allCases) { Text($0.title).tag($0) }
                }
                if windowBackground == .solidColor {
                    ColorPicker("Colour", selection: colorBinding, supportsOpacity: false)
                }
                HelpText(backgroundHelp)
            }

            Section("Pointer and timing") {
                Picker("Include the pointer", selection: $pointerMode) {
                    ForEach(PointerMode.allCases) { Text($0.title).tag($0) }
                }
                if pointerMode == .automatic {
                    HelpText("Automatic shows the pointer in delayed captures, where it's usually part of the picture, and hides it otherwise.")
                }
                Picker("Delayed capture", selection: $delay) {
                    ForEach(CaptureDelay.options, id: \.self) { Text("\($0) seconds").tag($0) }
                }
            }

            Section("Scrolling capture") {
                VStack(alignment: .leading, spacing: SnippySpacing.xs) {
                    Toggle("Scroll automatically", isOn: $scrollAutomatically)
                    HelpText(scrollHelp)
                    if scrollAutomatically && !permissions.accessibilityGranted {
                        Button("Allow Accessibility…") {
                            permissions.requestAccessibility()
                            SystemSettingsLink.accessibility.open()
                        }
                    }
                }
                Picker("Maximum length", selection: $scrollMaxPixels) {
                    ForEach(ScrollCaptureLimit.options, id: \.self) { Text(ScrollCaptureLimit.title($0)).tag($0) }
                }
            }

            Section("Fullscreen capture") {
                VStack(alignment: .leading, spacing: SnippySpacing.xs) {
                    Toggle("Combine all displays into one image", isOn: $combineAllDisplays)
                    HelpText(combineAllDisplays
                             ? "Displays are placed as arranged in System Settings → Displays, at the highest resolution among them."
                             : "Fullscreen capture takes the display your pointer is on.")
                }
            }
        }
        // Keeps the Accessibility status current while it's being granted in System Settings.
        .onAppear { permissions.beginPolling() }
        .onDisappear { permissions.endPolling() }
    }

    private var scrollHelp: String {
        if !scrollAutomatically {
            return "You scroll the content yourself; Snippy stitches it as you go and finishes at the end, or when you press Return or Esc."
        }
        return permissions.accessibilityGranted
            ? "Snippy scrolls the selected area to the end, or until you press Return or Esc. Select only the part that scrolls for the cleanest result."
            : "Needs Accessibility permission to send scroll events. Until it's allowed, you scroll and Snippy follows."
    }

    private var backgroundHelp: String {
        switch windowBackground {
        case .wallpaper: "The window on your desktop picture, with a margin so its shadow shows."
        case .transparent: "The window and its shadow on a transparent background. JPEG fills the transparency with black, so use PNG or HEIC."
        case .solidColor: "The window and its shadow on a colour of your choice."
        case .trimShadow: "Just the window, cut tight to its edges with no shadow."
        }
    }

    private var colorBinding: Binding<Color> {
        Binding(
            get: {
                let rgb = SRGBColor(hex: windowColorHex) ?? PreferenceDefaults.defaultWindowBackgroundColor
                return Color(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue)
            },
            set: { color in
                guard let srgb = NSColor(color).usingColorSpace(.sRGB) else { return }
                windowColorHex = SRGBColor(red: srgb.redComponent, green: srgb.greenComponent, blue: srgb.blueComponent).hex
            })
    }
}
