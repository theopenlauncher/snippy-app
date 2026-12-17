// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SnippyCore
import SnippyDesign

/// Owns every long-lived service and wires them together. Created once at launch.
///
/// Services receive their collaborators explicitly; nothing reaches for a global singleton.
final class AppEnvironment {

    let preferences: Preferences
    let permissions: PermissionsService
    let launchAtLogin: LaunchAtLoginService
    let activationPolicy: ActivationPolicyController
    let toasts: ToastCenter
    let clipboard: ClipboardService
    let saveService: SaveService
    let captureService: ScreenCaptureService
    let hotkeys: HotkeyCenter
    let updates: UpdateService

    private(set) var captureCoordinator: CaptureCoordinator!
    private var statusItem: StatusItemController!
    private var mainMenu: MainMenuController!
    private lazy var settingsWindow = SettingsWindowController(environment: self)
    private lazy var onboardingWindow = OnboardingWindowController(environment: self)
    private var onboardingWindowCreated = false
    private var viewers: [CaptureWindowController] = []

    /// How long after the last screenshot was taken or its window closed that reopening Snippy
    /// (Finder, Spotlight, Dock) shows that screenshot again instead of Settings.
    static let recentCaptureLifetime: TimeInterval = 60 * 60
    /// The latest screenshot and when it was last in use: taken, or its window closed. Kept in
    /// memory only, so it doesn't outlive the process.
    private var recentCapture: (capture: CapturedImage, lastUsed: Date)?

    init(defaults: UserDefaults = .standard) {
        preferences = Preferences(defaults: defaults)
        preferences.registerDefaults()
        permissions = PermissionsService()
        launchAtLogin = LaunchAtLoginService()
        activationPolicy = ActivationPolicyController(preferences: preferences)
        toasts = ToastCenter(preferences: preferences)
        clipboard = ClipboardService()
        saveService = SaveService(preferences: preferences)
        captureService = ScreenCaptureService()
        hotkeys = HotkeyCenter(preferences: preferences)
        updates = UpdateService()
    }

    func start() {
        DispatchQueue.global(qos: .utility).async { DragExport.cleanUpLeftovers() }
        // Load the Vision models now so the first Copy Text or QR Code doesn't wait for them.
        DispatchQueue.global(qos: .utility).async { TextRecognizer.warmUp() }
        captureCoordinator = CaptureCoordinator(environment: self)
        mainMenu = MainMenuController(environment: self)
        NSApp.mainMenu = mainMenu.menu
        statusItem = StatusItemController(environment: self)

        hotkeys.onTrigger = { [weak self] action in self?.perform(action) }
        hotkeys.start()
        activationPolicy.update()

        // Pick up a Screen Recording grant made in System Settings while Snippy runs, instead of
        // waiting for a relaunch.
        permissions.onScreenRecordingGranted = { [weak self] in self?.screenRecordingWasGranted() }
        permissions.startWatching()

        updates.onUpdateFound = { [weak self] version in
            guard let self else { return }
            toasts.show(ToastContent(symbol: "arrow.down.circle", title: "Snippy \(version) is available",
                                     actionTitle: "View")) { [weak self] in self?.checkForUpdates() }
        }
        updates.start()

        if !preferences.hasCompletedOnboarding || !permissions.screenRecordingGranted {
            showOnboarding()
        }
    }

    // MARK: - Actions

    func perform(_ action: HotkeyAction) {
        switch action {
        case .captureFullscreen: captureCoordinator.perform(.fullscreen)
        case .captureArea: captureCoordinator.perform(.area)
        case .repeatArea: captureCoordinator.perform(.repeatArea)
        case .captureActiveWindow: captureCoordinator.perform(.activeWindow)
        case .captureAnyWindow: captureCoordinator.perform(.anyWindow)
        case .captureScrolling: captureCoordinator.perform(.scrolling)
        case .captureDelayed: captureCoordinator.perform(.delayed(seconds: preferences.captureDelaySeconds))
        case .recognizeText: captureCoordinator.perform(.recognizeText)
        }
    }

    func showSettings(tab: SettingsTab? = nil) {
        settingsWindow.show(tab: tab)
    }

    func showOnboarding() {
        onboardingWindowCreated = true
        onboardingWindow.show()
    }

    /// Screen Recording was just switched on. Brings the setup window back from System Settings so
    /// the user sees they're ready, or confirms with a toast if it's closed.
    private func screenRecordingWasGranted() {
        if onboardingWindowCreated, onboardingWindow.window?.isVisible == true {
            onboardingWindow.show()
        } else {
            toasts.show(ToastContent(symbol: "checkmark.circle", title: "Screen Recording allowed",
                                     detail: "Snippy is ready to capture."))
        }
    }

    func checkForUpdates() {
        activationPolicy.activate()
        updates.checkForUpdates()
    }

    func showAbout() {
        activationPolicy.activate()
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: NSAttributedString(
                string: "Free and open-source screenshot tool for macOS.\nLicensed under the GNU GPL v3. No telemetry, no accounts.",
                attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]),
        ])
    }

    func pulseStatusItem() {
        statusItem.pulse()
    }

    /// Opens a capture in a viewer window (the full editor replaces this in Milestone 3).
    func openViewer(for capture: CapturedImage) {
        let controller = CaptureWindowController(capture: capture, environment: self)
        controller.onClose = { [weak self, weak controller] in
            self?.viewers.removeAll { $0 === controller }
            self?.touchRecentCapture(capture)
        }
        viewers.append(controller)
        controller.present()
    }

    // MARK: - Recent capture

    /// Remembers a just-taken screenshot so reopening Snippy can bring it back.
    func rememberRecentCapture(_ capture: CapturedImage) {
        recentCapture = (capture, Date())
    }

    /// Restarts the clock when the recent screenshot's window closes. A window showing an older
    /// screenshot doesn't replace a newer one.
    private func touchRecentCapture(_ capture: CapturedImage) {
        guard let recent = recentCapture, recent.capture.image === capture.image else { return }
        recentCapture = (capture, Date())
    }

    /// What reopening Snippy does when none of its windows is visible: shows the latest screenshot
    /// if it was taken or closed within the last hour, otherwise opens Settings.
    func handleReopen() {
        guard let recent = recentCapture else {
            showSettings()
            return
        }
        guard Date().timeIntervalSince(recent.lastUsed) < Self.recentCaptureLifetime else {
            recentCapture = nil // release the image
            showSettings()
            return
        }
        // Its window may still exist, minimized: bring that back rather than opening a second one.
        if let existing = viewers.first(where: { $0.capture.image === recent.capture.image }) {
            existing.bringToFront()
        } else {
            openViewer(for: recent.capture)
        }
    }
}
