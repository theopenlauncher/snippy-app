// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import ApplicationServices
import CoreGraphics
import Observation
import ScreenCaptureKit

/// Single source of truth for macOS privacy permissions (ARCHITECTURE.md §4).
@Observable
final class PermissionsService {

    private(set) var screenRecordingGranted: Bool
    private(set) var accessibilityGranted: Bool
    /// The user asked for Screen Recording this session. If it still reads "not granted" after
    /// they turned Snippy on, macOS needs Snippy to relaunch before the grant takes effect.
    private(set) var screenRecordingRequested = false
    /// Called on the main thread when Screen Recording goes from missing to allowed while Snippy
    /// runs, e.g. the user just switched it on in System Settings.
    @ObservationIgnored var onScreenRecordingGranted: (() -> Void)?

    @ObservationIgnored private var accessibilityRequested = false
    /// ScreenCaptureKit confirmed access this session. `CGPreflightScreenCaptureAccess()` caches
    /// its answer per process, so after a grant it can keep saying "no" until Snippy relaunches,
    /// while ScreenCaptureKit (which Snippy captures with) already works.
    @ObservationIgnored private var liveScreenRecordingConfirmed = false
    @ObservationIgnored private var probeInFlight = false

    @ObservationIgnored private var pollTimer: Timer?
    @ObservationIgnored private var pollClients = 0
    @ObservationIgnored private var watchTimer: Timer?
    @ObservationIgnored private var activationObserver: NSObjectProtocol?

    init() {
        screenRecordingGranted = CGPreflightScreenCaptureAccess()
        accessibilityGranted = AXIsProcessTrusted()
    }

    func refresh() {
        let screen = liveScreenRecordingConfirmed || CGPreflightScreenCaptureAccess()
        setScreenRecordingGranted(screen)
        let accessibility = AXIsProcessTrusted()
        if accessibility != accessibilityGranted { accessibilityGranted = accessibility }
        if !screen { probeScreenRecording() }
        updateWatching()
    }

    private func setScreenRecordingGranted(_ granted: Bool) {
        guard granted != screenRecordingGranted else { return }
        screenRecordingGranted = granted
        if granted { onScreenRecordingGranted?() }
    }

    /// Asks ScreenCaptureKit whether capture works right now, which reflects a grant made while
    /// Snippy runs. Only once macOS has asked the user: before that, the call itself would bring
    /// up the system prompt.
    private func probeScreenRecording() {
        guard screenRecordingRequested, !probeInFlight else { return }
        probeInFlight = true
        SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: true) { [weak self] content, _ in
            let allowed = content != nil
            DispatchQueue.main.async {
                guard let self else { return }
                self.probeInFlight = false
                guard allowed, !self.liveScreenRecordingConfirmed else { return }
                self.liveScreenRecordingConfirmed = true
                self.setScreenRecordingGranted(true)
                self.updateWatching()
            }
        }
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
        liveScreenRecordingConfirmed = false
        // A capture attempt means macOS has already shown its prompt, so probing is safe.
        screenRecordingRequested = true
        screenRecordingGranted = false
        updateWatching()
    }

    // MARK: Accessibility (used by scrolling capture)

    func requestAccessibility() {
        accessibilityRequested = true
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        accessibilityGranted = AXIsProcessTrustedWithOptions(options)
        updateWatching()
    }

    // MARK: Watching for grants

    /// Keeps checking in the background, with no permissions window open, until Screen Recording
    /// (and Accessibility, once requested) is allowed, so a grant made in System Settings is picked
    /// up without relaunching. Called once at launch; stops by itself.
    func startWatching() {
        if activationObserver == nil {
            // Coming back from System Settings is the likeliest moment for a change.
            activationObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        refresh()
    }

    private var needsWatching: Bool {
        !screenRecordingGranted || (accessibilityRequested && !accessibilityGranted)
    }

    private func updateWatching() {
        guard activationObserver != nil else { return }
        if needsWatching {
            guard watchTimer == nil else { return }
            let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            timer.tolerance = 0.5
            RunLoop.main.add(timer, forMode: .common)
            watchTimer = timer
        } else {
            watchTimer?.invalidate()
            watchTimer = nil
        }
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
