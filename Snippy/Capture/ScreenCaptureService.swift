// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import ScreenCaptureKit
import SnippyCore

enum CaptureError: LocalizedError {
    case permissionDenied
    case noDisplay
    case failed(underlying: Error)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            "Snippy doesn't have permission to record the screen."
        case .noDisplay:
            "Snippy couldn't find the display to capture. If you just connected or disconnected a display, try again."
        case .failed(let underlying):
            underlying.localizedDescription
        }
    }

    /// Whether the error means macOS refused access (TCC), as opposed to a transient failure.
    static func isPermissionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == SCStreamErrorDomain && nsError.code == SCStreamError.Code.userDeclined.rawValue
    }
}

/// One-shot captures with ScreenCaptureKit (`SCScreenshotManager`, macOS 14+).
final class ScreenCaptureService {

    /// Captures the entire display containing `point` (Cocoa global coordinates).
    func captureDisplay(containing point: CGPoint, includePointer: Bool) async throws -> CapturedImage {
        let screens = NSScreen.screens.compactMap { screen -> DisplayDescriptor? in
            guard let id = screen.displayID else { return nil }
            return DisplayDescriptor(id: id, frame: screen.frame, scale: screen.backingScaleFactor)
        }
        guard let target = ScreenGeometry.display(containing: point, in: screens) else { throw CaptureError.noDisplay }
        let frontmostApp = NSWorkspace.shared.frontmostApplication?.localizedName

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw CaptureError.isPermissionError(error) ? CaptureError.permissionDenied : CaptureError.failed(underlying: error)
        }
        guard let display = content.displays.first(where: { $0.displayID == target.id }) else {
            throw CaptureError.noDisplay
        }

        // Keep Snippy's own windows (toasts, viewers) out of the picture.
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ownWindows = content.windows.filter { $0.owningApplication?.processID == ownPID }
        let filter = SCContentFilter(display: display, excludingWindows: ownWindows)

        let configuration = SCStreamConfiguration()
        let pixels = target.pixelSize
        configuration.width = pixels.width
        configuration.height = pixels.height
        configuration.scalesToFit = false
        configuration.showsCursor = includePointer
        configuration.captureResolution = .best
        configuration.ignoreShadowsDisplay = false

        let image: CGImage
        do {
            image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        } catch {
            throw CaptureError.isPermissionError(error) ? CaptureError.permissionDenied : CaptureError.failed(underlying: error)
        }

        // Derive the real scale from the pixels we got, in case the system delivered a different size.
        let scale = CGFloat(image.width) / max(target.frame.width, 1)
        return CapturedImage(image: image,
                             scale: scale.isFinite && scale > 0 ? scale : target.scale,
                             sourceRect: target.frame,
                             displayID: target.id,
                             kind: .fullscreen,
                             date: Date(),
                             frontmostAppName: frontmostApp)
    }
}

extension NSScreen {
    /// The CoreGraphics display ID backing this screen.
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
