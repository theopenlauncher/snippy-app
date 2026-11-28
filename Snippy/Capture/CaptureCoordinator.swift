// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SnippyCore
import SnippyDesign

/// Orchestrates a capture: permission check → capture → after-capture actions → feedback.
final class CaptureCoordinator {

    private unowned let environment: AppEnvironment
    private var isCapturing = false

    init(environment: AppEnvironment) {
        self.environment = environment
    }

    func capture(_ kind: CaptureKind) {
        guard !isCapturing else { return }
        let permissions = environment.permissions
        permissions.refresh()
        guard permissions.screenRecordingGranted else {
            environment.showOnboarding()
            return
        }
        isCapturing = true
        let pointer = NSEvent.mouseLocation
        let includePointer = environment.preferences.includePointer

        Task {
            defer { isCapturing = false }
            do {
                let capture: CapturedImage
                switch kind {
                case .fullscreen:
                    capture = try await environment.captureService.captureDisplay(containing: pointer,
                                                                                  includePointer: includePointer)
                }
                await handle(capture)
            } catch CaptureError.permissionDenied {
                permissions.noteScreenRecordingDenied()
                environment.showOnboarding()
            } catch {
                presentError(error)
            }
        }
    }

    /// Runs the after-capture actions chosen in Settings → Capture.
    private func handle(_ capture: CapturedImage) async {
        var actions = environment.preferences.afterCaptureActions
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
            environment.openViewer(for: capture)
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

    private func presentError(_ error: Error) {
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
