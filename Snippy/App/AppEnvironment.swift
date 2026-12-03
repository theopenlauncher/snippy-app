// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SnippyCore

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

    private(set) var captureCoordinator: CaptureCoordinator!
    private var statusItem: StatusItemController!
    private var mainMenu: MainMenuController!
    private lazy var settingsWindow = SettingsWindowController(environment: self)
    private lazy var onboardingWindow = OnboardingWindowController(environment: self)
    private var viewers: [CaptureWindowController] = []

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
        case .captureDelayed: captureCoordinator.perform(.delayed(seconds: preferences.captureDelaySeconds))
        case .recognizeText: captureCoordinator.perform(.recognizeText)
        }
    }

    func showSettings(tab: SettingsTab? = nil) {
        settingsWindow.show(tab: tab)
    }

    func showOnboarding() {
        onboardingWindow.show()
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
        }
        viewers.append(controller)
        controller.present()
    }
}
