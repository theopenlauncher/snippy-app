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
    /// Frozen overlay to choose an area or window first, then a countdown, then a live capture
    /// of what was chosen.
    case delayed(seconds: Int)
    /// Frozen overlay; the selected area's text (or QR code) is copied instead of the image.
    case recognizeText
    /// Frozen overlay to choose an area or window, then its content is scrolled and stitched
    /// into one tall image. Running it again during the capture finishes it.
    case scrolling
}

/// What happens to the pixels once they're captured.
private enum CapturePurpose {
    /// The after-capture actions from Settings (show, copy, save).
    case screenshot
    /// Instant Text/QR Recognition: copy what's written in the image, keep no image.
    case recognizeText
    /// The area or window is where a scrolling capture runs; the frozen image isn't kept.
    case scrolling
}

/// Orchestrates a capture: permission check → capture → after-capture actions → feedback.
final class CaptureCoordinator {

    private unowned let environment: AppEnvironment
    private var isCapturing = false
    private var overlay: OverlayController?
    private var scrollSession: ScrollCaptureSession?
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
        // The scrolling-capture shortcut again finishes the capture in progress.
        if case .scrolling = request, let scrollSession {
            scrollSession.finish()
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
        case .recognizeText: runOverlay(mode: .area, delayed: false, purpose: .recognizeText)
        case .scrolling: runOverlay(mode: .area, delayed: false, purpose: .scrolling)
        case .repeatArea: repeatLastArea()
        case .activeWindow: captureActiveWindow()
        case .delayed(let seconds): runOverlay(mode: .area, delaySeconds: seconds)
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

    private func captureWindow(_ window: WindowInfo, delayed: Bool, purpose: CapturePurpose = .screenshot) {
        let includePointer = preferences.pointerMode.includesPointer(delayed: delayed)
        let background = preferences.windowBackground
        let color = preferences.windowBackgroundColor
        run {
            let capture = try await self.environment.captureService.captureWindow(
                window, background: background, color: color, includePointer: includePointer)
            await self.deliver(capture, isArea: false, purpose: purpose)
        }
    }

    /// Freezes every display, then lets the user pick an area or a window on the frozen images.
    ///
    /// With `delaySeconds`, the frozen images are only a backdrop for choosing: once an area or
    /// window is picked, a countdown runs and then that area or window is captured live.
    private func runOverlay(mode: OverlayController.Mode, delayed: Bool = false, delaySeconds: Int? = nil,
                            purpose: CapturePurpose = .screenshot) {
        guard !isCapturing else { return }
        isCapturing = true
        let delayed = delayed || delaySeconds != nil
        // The pointer would only get in the way of recognition. In a delayed capture the frozen
        // images are never kept, so the pointer is left out of them.
        let includePointer = purpose == .screenshot && delaySeconds == nil
            && preferences.pointerMode.includesPointer(delayed: delayed)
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
                case .area(let rect) where purpose == .scrolling:
                    self.startScrolling(in: rect)
                case .window(let window) where purpose == .scrolling:
                    self.startScrolling(in: window.frame)
                case .area(let rect) where delaySeconds != nil:
                    if purpose == .screenshot { self.preferences.lastAreaRect = rect }
                    self.afterCountdown(seconds: delaySeconds!) { self.captureLiveArea(rect, purpose: purpose) }
                case .window(let window) where delaySeconds != nil:
                    self.afterCountdown(seconds: delaySeconds!) {
                        self.captureWindow(window, delayed: true, purpose: purpose)
                    }
                case .area(let rect):
                    self.isCapturing = false
                    do {
                        let capture = try ScreenCaptureService.crop(rect, from: snapshots, layout: layout,
                                                                    kind: .area, frontmostAppName: frontmostApp)
                        if purpose == .screenshot { self.preferences.lastAreaRect = rect }
                        Task { await self.deliver(capture, isArea: true, purpose: purpose) }
                    } catch {
                        self.presentError(error)
                    }
                case .window(let window):
                    self.isCapturing = false
                    self.captureWindow(window, delayed: delayed, purpose: purpose)
                }
            }
        }
    }

    /// Scrolls the content of `rect` and stitches it into one image (ARCHITECTURE.md §3.2). The
    /// busy flag stays set until the session ends.
    private func startScrolling(in rect: CGRect) {
        let layout = ScreenCaptureService.currentLayout()
        guard let display = layout.dominantDisplay(for: rect) else {
            isCapturing = false
            presentError(CaptureError.noDisplay)
            return
        }
        // Scrolling capture works on one display: the part of the selection on the main one.
        let region = rect.intersection(display.frame)
        environment.permissions.refresh()
        let automatic = environment.permissions.accessibilityGranted && preferences.scrollCaptureAutomatic
        let session = ScrollCaptureSession(region: region, display: display,
                                           mode: automatic ? .automatic : .manual,
                                           maxPixels: preferences.scrollCaptureMaxPixels,
                                           environment: environment)
        scrollSession = session
        session.start { [weak self] outcome in
            guard let self else { return }
            self.scrollSession = nil
            self.isCapturing = false
            switch outcome {
            case .cancelled:
                break
            case .failed(let error):
                self.handleCaptureError(error)
            case .finished(let capture):
                Task { await self.handle(capture, isArea: false) }
            }
        }
    }

    /// Shows the countdown HUD, then runs `capture`. The busy flag stays set throughout, so other
    /// shortcuts are ignored; cancelling (HUD click or the shortcut again) clears it.
    private func afterCountdown(seconds: Int, then capture: @escaping () -> Void) {
        countdown.start(seconds: seconds, onCancel: { [weak self] in
            self?.isCapturing = false
        }, completion: { [weak self] in
            self?.isCapturing = false
            capture()
        })
    }

    /// Captures an area chosen earlier from what's on screen now (the end of a delayed capture).
    private func captureLiveArea(_ rect: CGRect, purpose: CapturePurpose) {
        let includePointer = purpose == .screenshot && preferences.pointerMode.includesPointer(delayed: true)
        run {
            let capture = try await self.environment.captureService.captureRegion(rect, includePointer: includePointer)
            await self.deliver(capture, isArea: true, purpose: purpose)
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

    private func deliver(_ capture: CapturedImage, isArea: Bool, purpose: CapturePurpose) async {
        switch purpose {
        case .screenshot: await handle(capture, isArea: isArea)
        case .recognizeText: await recognizeText(in: capture)
        case .scrolling: await handle(capture, isArea: isArea)
        }
    }

    /// Instant Text/QR Recognition: decodes QR codes, else reads the text, and copies the result.
    private func recognizeText(in capture: CapturedImage) async {
        let image = capture.image
        let result: RecognitionResult
        do {
            result = try await Task.detached(priority: .userInitiated) {
                try TextRecognizer.recognize(in: image)
            }.value
        } catch {
            environment.toasts.show(ToastContent(symbol: "exclamationmark.triangle", title: "Couldn't read the text",
                                                 detail: error.localizedDescription))
            return
        }

        guard let string = result.clipboardString else {
            environment.toasts.show(ToastContent(symbol: "text.viewfinder", title: "No text or QR code found",
                                                 detail: "Try selecting a larger or sharper area."))
            return
        }
        environment.clipboard.copy(string)
        environment.pulseStatusItem()

        switch result {
        case .codes(let payloads):
            let link = payloads.count == 1 ? Self.webURL(payloads[0]) : nil
            let title = payloads.count == 1 ? (link != nil ? "QR code link copied" : "QR code copied")
                                            : "\(payloads.count) codes copied"
            environment.toasts.show(ToastContent(symbol: "qrcode", title: title, detail: string,
                                                 actionTitle: link == nil ? nil : "Open Link"),
                                    action: link.map { url in { NSWorkspace.shared.open(url) } })
        case .text(let text):
            let joined = TextRecognizer.joiningLines(text)
            let canJoin = joined != text
            let clipboard = environment.clipboard
            environment.toasts.show(ToastContent(symbol: "text.viewfinder", title: "Text copied", detail: text,
                                                 actionTitle: canJoin ? "Join Lines" : nil),
                                    action: canJoin ? { clipboard.copy(joined) } : nil)
        case .nothing:
            break
        }
    }

    /// An http(s) link worth offering to open. Other schemes (Wi-Fi, mailto, app links) are only copied.
    private static func webURL(_ payload: String) -> URL? {
        guard let url = URL(string: payload.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", url.host != nil
        else { return nil }
        return url
    }

    /// Runs the after-capture actions chosen in Settings → Capture.
    private func handle(_ capture: CapturedImage, isArea: Bool) async {
        var actions = preferences.afterCaptureActions
        if actions.isEmpty { actions = [.show] } // never silently drop a capture
        environment.pulseStatusItem()
        environment.rememberRecentCapture(capture)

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
