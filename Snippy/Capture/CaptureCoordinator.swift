// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SnippyCore
import SnippyDesign

/// Every way of starting a capture.
enum CaptureRequest {
    /// The display under the pointer — or all displays combined, if that's turned on.
    case fullscreen
    /// Frozen overlay, area selection.
    case area
    /// The last area again, no selection step.
    case repeatArea
    /// The frontmost app's front window.
    case activeWindow
    /// Frozen overlay, straight into window picking.
    case anyWindow
    /// Countdown, then the frozen overlay.
    case delayed(seconds: Int)
}

/// Orchestrates a capture: permission check → capture → after-capture actions → feedback.
final class CaptureCoordinator {

    private unowned let environment: AppEnvironment
    private var isCapturing = false
    private var overlay: OverlayController?
    private let countdown = CountdownHUD()
    private lazy var thumbnail = ThumbnailController(environment: environment)

    private var preferences: Preferences { environment.preferences }

    init(environment: AppEnvironment) {
        self.environment = environment
    }

    func perform(_ request: CaptureRequest) {
        // Running Delayed Capture again during the countdown cancels it.
        if case .delayed = request, countdown.isRunning {
            countdown.cancel()
            isCapturing = false
            return
        }
        guard !isCapturing else { return }
        let permissions = environment.permissions
        permissions.refresh()
        guard permissions.screenRecordingGranted else {
            environment.showOnboarding()
            return
        }
        thumbnail.dismiss(animated: false)

        switch request {
        case .fullscreen: captureFullscreen()
        case .area: runOverlay(mode: .area, delayed: false)
        case .anyWindow: runOverlay(mode: .window, delayed: false)
        case .repeatArea: repeatLastArea()
        case .activeWindow: captureActiveWindow()
        case .delayed(let seconds):
            isCapturing = true
            countdown.start(seconds: seconds) { [weak self] in
                self?.isCapturing = false
                self?.runOverlay(mode: .area, delayed: true)
            }
        }
    }

    // MARK: - Modes

    private func captureFullscreen() {
        let pointer = NSEvent.mouseLocation
        let includePointer = preferences.pointerMode.includesPointer(delayed: false)
        let combine = preferences.combineAllDisplays
        run {
            let capture = combine
                ? try await self.environment.captureService.captureAllDisplays(includePointer: includePointer)
                : try await self.environment.captureService.captureDisplay(containing: pointer, includePointer: includePointer)
            await self.handle(capture, isArea: false)
        }
    }

    private func repeatLastArea() {
        guard let rect = preferences.lastAreaRect,
              !ScreenCaptureService.currentLayout().displays(intersecting: rect).isEmpty else {
            // Nothing to repeat yet (or that display is gone): select an area instead.
            runOverlay(mode: .area, delayed: false)
            return
        }
        let includePointer = preferences.pointerMode.includesPointer(delayed: false)
        run {
            let capture = try await self.environment.captureService.captureRegion(rect, includePointer: includePointer)
            await self.handle(capture, isArea: true)
        }
    }

    private func captureActiveWindow() {
        guard let window = WindowList.activeWindow() else {
            environment.toasts.show(ToastContent(symbol: "macwindow", title: "No active window",
                                                 detail: "Click a window to capture it."))
            runOverlay(mode: .window, delayed: false)
            return
        }
        captureWindow(window, delayed: false)
    }

    private func captureWindow(_ window: WindowInfo, delayed: Bool) {
        let includePointer = preferences.pointerMode.includesPointer(delayed: delayed)
        let background = preferences.windowBackground
        let color = preferences.windowBackgroundColor
        run {
            let capture = try await self.environment.captureService.captureWindow(
                window, background: background, color: color, includePointer: includePointer)
            await self.handle(capture, isArea: false)
        }
    }

    /// Freezes every display, then lets the user pick an area or a window on the frozen images.
    private func runOverlay(mode: OverlayController.Mode, delayed: Bool) {
        guard !isCapturing else { return }
        isCapturing = true
        let includePointer = preferences.pointerMode.includesPointer(delayed: delayed)
        let frontmostApp = NSWorkspace.shared.frontmostApplication?.localizedName
        // Read the window list before the overlay exists, so it matches the frozen picture.
        let windows = WindowList.onScreenWindows()
        let layout = ScreenCaptureService.currentLayout()

        Task {
            let snapshots: [DisplaySnapshot]
            do {
                snapshots = try await environment.captureService.snapshotDisplays(includePointer: includePointer)
            } catch {
                isCapturing = false
                handleCaptureError(error)
                return
            }
            let overlay = OverlayController(snapshots: snapshots, layout: layout, windows: windows,
                                            mode: mode, preferences: preferences)
            self.overlay = overlay
            overlay.begin { [weak self] result in
                guard let self else { return }
                self.overlay = nil
                switch result {
                case .cancelled:
                    self.isCapturing = false
                case .area(let rect):
                    self.isCapturing = false
                    do {
                        let capture = try ScreenCaptureService.crop(rect, from: snapshots, layout: layout,
                                                                    kind: .area, frontmostAppName: frontmostApp)
                        self.preferences.lastAreaRect = rect
                        Task { await self.handle(capture, isArea: true) }
                    } catch {
                        self.presentError(error)
                    }
                case .window(let window):
                    self.isCapturing = false
                    self.captureWindow(window, delayed: delayed)
                }
            }
        }
    }

    /// Runs an async capture with the busy flag and error handling.
    private func run(_ body: @escaping () async throws -> Void) {
        isCapturing = true
        Task {
            defer { isCapturing = false }
            do {
                try await body()
            } catch {
                handleCaptureError(error)
            }
        }
    }

    private func handleCaptureError(_ error: Error) {
        if case CaptureError.permissionDenied = error {
            environment.permissions.noteScreenRecordingDenied()
            environment.showOnboarding()
        } else {
            presentError(error)
        }
    }

    // MARK: - After capture

    /// Runs the after-capture actions chosen in Settings → Capture.
    private func handle(_ capture: CapturedImage, isArea: Bool) async {
        var actions = preferences.afterCaptureActions
        if actions.isEmpty { actions = [.show] } // never silently drop a capture
        environment.pulseStatusItem()

        var copied = false
        var savedURL: URL?

        if actions.contains(.copy) {
            copied = await environment.clipboard.copy(capture)
        }
        if actions.contains(.save) {
            do {
                savedURL = try await environment.saveService.save(capture)
            } catch {
                presentError(error)
            }
        }
        if actions.contains(.show) {
            if isArea && preferences.areaShowsThumbnail {
                thumbnail.show(capture)
            } else {
                environment.openViewer(for: capture)
            }
        }
        confirm(copied: copied, savedURL: savedURL)
    }

    private func confirm(copied: Bool, savedURL: URL?) {
        switch (copied, savedURL) {
        case (true, let url?):
            environment.toasts.show(ToastContent(symbol: "checkmark.circle", title: "Screenshot copied and saved",
                                                 detail: SaveService.displayPath(url), actionTitle: "Show in Finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        case (false, let url?):
            environment.toasts.show(ToastContent(symbol: "square.and.arrow.down", title: "Screenshot saved",
                                                 detail: SaveService.displayPath(url), actionTitle: "Show in Finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        case (true, nil):
            environment.toasts.show(ToastContent(symbol: "doc.on.doc", title: "Screenshot copied"))
        case (false, nil):
            break
        }
    }

    func presentError(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        if let saveError = error as? SaveService.SaveError {
            alert.messageText = "Couldn't save the screenshot"
            alert.informativeText = saveError.localizedDescription
            alert.addButton(withTitle: "Choose Folder…")
            alert.addButton(withTitle: "Cancel")
            environment.activationPolicy.activate()
            if alert.runModal() == .alertFirstButtonReturn {
                environment.showSettings(tab: .output)
            }
            return
        }
        alert.messageText = "Couldn't take the screenshot"
        alert.informativeText = error.localizedDescription
        environment.activationPolicy.activate()
        alert.runModal()
    }
}
