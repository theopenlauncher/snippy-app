// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SnippyCore
import SnippyDesign
import SwiftUI

/// Click to record a global shortcut. While recording: type a combination, ⎋ cancels, ⌫ clears.
struct ShortcutRecorder: View {

    let action: HotkeyAction
    let hotkeys: HotkeyCenter

    @State private var isRecording = false
    @State private var monitor: Any?
    @State private var message: String?

    var body: some View {
        let _ = hotkeys.revision // re-render when bindings change
        let combo = hotkeys.combo(for: action)
        VStack(alignment: .trailing, spacing: SnippySpacing.xs) {
            HStack(spacing: SnippySpacing.s) {
                Button(action: toggleRecording) {
                    Group {
                        if isRecording {
                            Text("Type shortcut…").foregroundStyle(SnippyColor.accent)
                        } else if let combo {
                            KeyComboView(parts: hotkeys.displayParts(for: combo))
                        } else {
                            Text("Record Shortcut").foregroundStyle(SnippyColor.textSecondary)
                        }
                    }
                    .frame(minWidth: 120, minHeight: 22)
                }
                .help(isRecording ? "Press a key combination. Esc cancels, Delete clears." : "Click to record a new shortcut")
                .accessibilityLabel("\(action.title) shortcut")
                .accessibilityValue(combo.map { hotkeys.displayParts(for: $0).joined(separator: " ") } ?? "None")

                Button {
                    stopRecording()
                    message = hotkeys.setCombo(nil, for: action)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(SnippyColor.textTertiary)
                .help("Remove shortcut")
                .accessibilityLabel("Remove \(action.title) shortcut")
                .opacity(combo == nil ? 0 : 1)
                .disabled(combo == nil)
            }
            if let text = message ?? hotkeys.problems[action] {
                Text(text)
                    .font(SnippyFont.caption)
                    .foregroundStyle(SnippyColor.danger)
            }
        }
        .onDisappear(perform: stopRecording)
    }

    private func toggleRecording() {
        isRecording ? stopRecording() : startRecording()
    }

    private func startRecording() {
        guard !isRecording else { return }
        message = nil
        isRecording = true
        hotkeys.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            handle(event)
            return nil // swallow while recording
        }
    }

    private func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        hotkeys.resume()
    }

    private func handle(_ event: NSEvent) {
        let modifiers = KeyCombo.Modifiers(cocoaFlags: event.modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue)
        let keyCode = UInt32(event.keyCode)

        if modifiers.isEmpty && keyCode == KeyCodes.escape {
            stopRecording()
            return
        }
        if modifiers.isEmpty && (keyCode == KeyCodes.delete || keyCode == KeyCodes.forwardDelete) {
            stopRecording()
            message = hotkeys.setCombo(nil, for: action)
            return
        }
        let combo = KeyCombo(keyCode: keyCode, modifiers: modifiers)
        guard combo.isValidGlobalShortcut else {
            message = "Include ⌘, ⌥ or ⌃ so the shortcut doesn't interfere with typing."
            return
        }
        stopRecording()
        message = hotkeys.setCombo(combo, for: action)
    }
}
