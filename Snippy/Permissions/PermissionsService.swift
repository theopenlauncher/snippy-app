// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import ApplicationServices
import CoreGraphics
import Observation

/// Single source of truth for macOS privacy permissions (ARCHITECTURE.md §4).
@Observable
final class PermissionsService {

    private(set) var screenRecordingGranted: Bool
    private(set) var accessibilityGranted: Bool
    /// The user asked for Screen Recording this session. If it still reads "not granted", macOS
    /// probably needs Snippy to relaunch before the new grant takes effect.
    private(set) var screenRecordingRequested = false

    @ObservationIgnored private var pollTimer: Timer?
    @ObservationIgnored private var pollClients = 0

    init() {
        screenRecordingGranted = CGPreflightScreenCaptureAccess()
        accessibilityGranted = AXIsProcessTrusted()
    }

    func refresh() {
        let screen = CGPreflightScreenCaptureAccess()
        let accessibility = AXIsProcessTrusted()
        if screen != screenRecordingGranted { screenRecordingGranted = screen }
        if accessibility != accessibilityGranted { accessibilityGranted = accessibility }
    }

    // MARK: Screen Recording

    /// Shows the system prompt the first time; afterwards macOS no longer prompts, so we open
    /// the relevant System Settings pane instead.
    func requestScreenRecording() {
        let alreadyAsked = screenRecordingRequested
        screenRecordingRequested = true
        let granted = CGRequestScreenCaptureAccess()
        refresh()
        if !granted && alreadyAsked {
            SystemSettingsLink.screenRecording.open()
        }
    }

    /// Marks that a capture failed because macOS refused access.
    func noteScreenRecordingDenied() {
        screenRecordingGranted = false
    }

    // MARK: Accessibility (used by scrolling capture, Milestone 4)

    func requestAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        accessibilityGranted = AXIsProcessTrustedWithOptions(options)
    }

    // MARK: Install location

    /// Permissions and login items attach to a specific copy of the app. Running from a disk
    /// image, Downloads or a build folder is the most common cause of "permission keeps resetting".
    var isInstalledInApplicationsFolder: Bool {
        let path = Bundle.main.bundleURL.resolvingSymlinksInPath().path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix("/Applications/") || path.hasPrefix(home + "/Applications/")
    }

    var appLocationDescription: String {
        (Bundle.main.bundleURL.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }

    // MARK: Live polling while a permissions UI is visible

    func beginPolling() {
        pollClients += 1
        guard pollTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    func endPolling() {
        pollClients = max(0, pollClients - 1)
        if pollClients == 0 {
            pollTimer?.invalidate()
            pollTimer = nil
        }
    }
}

/// Deep links into System Settings panes.
enum SystemSettingsLink {
    case screenRecording
    case accessibility
    case keyboardShortcuts

    var url: URL {
        switch self {
        case .screenRecording:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
        case .accessibility:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        case .keyboardShortcuts:
            URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!
        }
    }

    func open() {
        NSWorkspace.shared.open(url)
    }
}
