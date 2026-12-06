// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import ImageIO
import ScreenCaptureKit
import SnippyCore

enum CaptureError: LocalizedError {
    case permissionDenied
    case noDisplay
    case windowUnavailable
    case failed(underlying: Error)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            "Snippy doesn't have permission to record the screen."
        case .noDisplay:
            "Snippy couldn't find the display to capture. If you just connected or disconnected a display, try again."
        case .windowUnavailable:
            "That window closed or moved to another Space before Snippy could capture it."
        case .failed(let underlying):
            underlying.localizedDescription
        }
    }

    /// Whether the error means macOS refused access (TCC), as opposed to a transient failure.
    static func isPermissionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == SCStreamErrorDomain && nsError.code == SCStreamError.Code.userDeclined.rawValue
    }

    static func wrap(_ error: Error) -> CaptureError {
        if let error = error as? CaptureError { return error }
        return isPermissionError(error) ? .permissionDenied : .failed(underlying: error)
    }
}

/// A frozen image of one display, taken at hotkey time.
struct DisplaySnapshot {
    let display: DisplayDescriptor
    let image: CGImage
}

/// One-shot captures with ScreenCaptureKit (`SCScreenshotManager`, macOS 14+).
final class ScreenCaptureService {

    /// The current display arrangement, from `NSScreen` (Cocoa global points).
    static func currentLayout() -> DisplayLayout {
        DisplayLayout(displays: NSScreen.screens.compactMap { screen in
            screen.displayID.map { DisplayDescriptor(id: $0, frame: screen.frame, scale: screen.backingScaleFactor) }
        })
    }

    // MARK: - Displays

    /// Captures every display (or only `ids`) at the same moment. Used by the frozen overlay,
    /// repeat-area and all-displays capture.
    func snapshotDisplays(_ ids: Set<UInt32>? = nil, includePointer: Bool) async throws -> [DisplaySnapshot] {
        let layout = Self.currentLayout()
        let targets = layout.displays.filter { ids?.contains($0.id) ?? true }
        guard !targets.isEmpty else { throw CaptureError.noDisplay }

        let content = try await shareableContent()
        let ownWindows = Self.ownWindows(in: content)
        let jobs: [(DisplayDescriptor, SCDisplay)] = targets.compactMap { target in
            content.displays.first { $0.displayID == target.id }.map { (target, $0) }
        }
        guard !jobs.isEmpty else { throw CaptureError.noDisplay }

        // Start every capture before awaiting any, so all displays are frozen at the same instant.
        let tasks = jobs.map { target, display in
            Task { () throws -> DisplaySnapshot in
                let filter = SCContentFilter(display: display, excludingWindows: ownWindows)
                let configuration = Self.configuration(pixels: target.pixelSize, displayID: target.id,
                                                         includePointer: includePointer)
                let image = try await Self.captureImage(filter: filter, configuration: configuration)
                return DisplaySnapshot(display: target, image: image)
            }
        }
        var snapshots: [DisplaySnapshot] = []
        do {
            for task in tasks { snapshots.append(try await task.value) }
        } catch {
            tasks.forEach { $0.cancel() }
            throw CaptureError.wrap(error)
        }
        return snapshots
    }

    /// Captures the entire display containing `point` (Cocoa global coordinates).
    func captureDisplay(containing point: CGPoint, includePointer: Bool) async throws -> CapturedImage {
        let layout = Self.currentLayout()
        guard let target = ScreenGeometry.display(containing: point, in: layout.displays) else { throw CaptureError.noDisplay }
        let frontmostApp = NSWorkspace.shared.frontmostApplication?.localizedName
        guard let snapshot = try await snapshotDisplays([target.id], includePointer: includePointer).first else {
            throw CaptureError.noDisplay
        }
        // Derive the real scale from the pixels we got, in case the system delivered a different size.
        let scale = CGFloat(snapshot.image.width) / max(target.frame.width, 1)
        return CapturedImage(image: snapshot.image,
                             scale: scale.isFinite && scale > 0 ? scale : target.scale,
                             sourceRect: target.frame,
                             displayID: target.id,
                             kind: .fullscreen,
                             frontmostAppName: frontmostApp)
    }

    /// Captures every display, combined into one image laid out as in System Settings → Displays.
    func captureAllDisplays(includePointer: Bool) async throws -> CapturedImage {
        let layout = Self.currentLayout()
        let snapshots = try await snapshotDisplays(includePointer: includePointer)
        return try Self.crop(layout.unionFrame, from: snapshots, layout: layout, kind: .allDisplays)
    }

    /// Captures a rectangle live (no overlay), e.g. *Repeat last area*.
    func captureRegion(_ rect: CGRect, includePointer: Bool) async throws -> CapturedImage {
        let layout = Self.currentLayout()
        let ids = Set(layout.displays(intersecting: rect).map(\.id))
        guard !ids.isEmpty else { throw CaptureError.noDisplay }
        let snapshots = try await snapshotDisplays(ids, includePointer: includePointer)
        return try Self.crop(rect, from: snapshots, layout: layout, kind: .area)
    }

    /// Crops a region out of already-taken snapshots (the frozen overlay's result).
    static func crop(_ rect: CGRect, from snapshots: [DisplaySnapshot], layout: DisplayLayout,
                     kind: CaptureKind, frontmostAppName: String? = nil) throws -> CapturedImage {
        let images = Dictionary(snapshots.map { ($0.display.id, $0.image) }, uniquingKeysWith: { first, _ in first })
        guard let result = RegionCompositor.compose(rect: rect, layout: layout, images: images) else {
            throw CaptureError.noDisplay
        }
        return CapturedImage(image: result.image,
                             scale: result.scale,
                             sourceRect: rect,
                             displayID: layout.dominantDisplay(for: rect)?.id,
                             kind: kind,
                             frontmostAppName: frontmostAppName ?? NSWorkspace.shared.frontmostApplication?.localizedName)
    }

    // MARK: - Windows

    /// Captures one window whole — even when other windows cover it — and applies the background.
    func captureWindow(_ window: WindowInfo, background: WindowBackground, color: SRGBColor,
                       includePointer: Bool) async throws -> CapturedImage {
        let content = try await shareableContent()
        guard let scWindow = content.windows.first(where: { $0.windowID == window.id }) else {
            throw CaptureError.windowUnavailable
        }
        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        // `contentRect` includes the shadow unless it's ignored; `pointPixelScale` is the scale of
        // the display the window is on.
        let scale = max(CGFloat(filter.pointPixelScale), 1)
        let configuration = SCStreamConfiguration()
        configuration.ignoreShadowsSingleWindow = !background.keepsShadow
        configuration.shouldBeOpaque = false
        configuration.showsCursor = includePointer
        configuration.captureResolution = .best
        configuration.scalesToFit = false
        let contentSize = background.keepsShadow ? filter.contentRect.size : scWindow.frame.size
        configuration.width = max(Int((contentSize.width * scale).rounded()), 1)
        configuration.height = max(Int((contentSize.height * scale).rounded()), 1)
        if let displayID = Self.currentLayout().dominantDisplay(for: window.frame)?.id {
            Self.applyColorSpace(of: displayID, to: configuration)
        }

        let image: CGImage
        do {
            image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        } catch {
            throw CaptureError.wrap(error)
        }
        let wallpaper = background == .wallpaper ? Self.wallpaper(for: window.frame) : nil
        let composed = WindowBackgroundComposer.compose(window: image, background: background, scale: scale,
                                                        color: color, wallpaper: wallpaper)
        let layout = Self.currentLayout()
        return CapturedImage(image: composed,
                             scale: scale,
                             sourceRect: window.frame,
                             displayID: layout.dominantDisplay(for: window.frame)?.id,
                             kind: .window,
                             frontmostAppName: window.ownerName.isEmpty ? nil : window.ownerName)
    }

    /// The desktop picture of the display a window is mostly on.
    private static func wallpaper(for frame: CGRect) -> CGImage? {
        let screen = NSScreen.screens.max {
            let a = $0.frame.intersection(frame), b = $1.frame.intersection(frame)
            return a.width * a.height < b.width * b.height
        } ?? NSScreen.main
        guard let screen, let url = NSWorkspace.shared.desktopImageURL(for: screen),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        // Downsample big (often 6K, HEIC) wallpapers: the backdrop is mostly hidden by the window.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 3000,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    // MARK: - Repeated region frames (scrolling capture)

    /// Captures the same rectangle of one display again and again, without the pointer and
    /// without any of Snippy's windows — including ones opened later, like the scrolling-capture
    /// controls and frame.
    struct RegionFrameSource {
        fileprivate let filter: SCContentFilter
        fileprivate let configuration: SCStreamConfiguration

        func capture() async throws -> CGImage {
            do {
                return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            } catch {
                throw CaptureError.wrap(error)
            }
        }
    }

    /// - Parameter rect: Cocoa global points, inside `display`.
    func frameSource(for rect: CGRect, on display: DisplayDescriptor) async throws -> RegionFrameSource {
        let content = try await shareableContent()
        guard let scDisplay = content.displays.first(where: { $0.displayID == display.id }) else {
            throw CaptureError.noDisplay
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ownApps = content.applications.filter { $0.processID == ownPID }
        let filter = ownApps.isEmpty
            ? SCContentFilter(display: scDisplay, excludingWindows: Self.ownWindows(in: content))
            : SCContentFilter(display: scDisplay, excludingApplications: ownApps, exceptingWindows: [])

        let configuration = SCStreamConfiguration()
        Self.applyColorSpace(of: display.id, to: configuration)
        // `sourceRect` is in the display's own points, origin top-left.
        configuration.sourceRect = CGRect(x: rect.minX - display.frame.minX, y: display.frame.maxY - rect.maxY,
                                          width: rect.width, height: rect.height)
        let pixels = ScreenGeometry.pixelSize(of: rect.size, scale: display.scale)
        configuration.width = max(pixels.width, 1)
        configuration.height = max(pixels.height, 1)
        configuration.scalesToFit = false
        configuration.showsCursor = false
        configuration.captureResolution = .best
        return RegionFrameSource(filter: filter, configuration: configuration)
    }

    // MARK: - Helpers

    private static func captureImage(filter: SCContentFilter, configuration: SCStreamConfiguration) async throws -> CGImage {
        try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    private func shareableContent() async throws -> SCShareableContent {
        do {
            return try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw CaptureError.wrap(error)
        }
    }

    /// Snippy's own windows (toasts, overlays, viewers) are kept out of the picture.
    private static func ownWindows(in content: SCShareableContent) -> [SCWindow] {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        return content.windows.filter { $0.owningApplication?.processID == ownPID }
    }

    private static func configuration(pixels: (width: Int, height: Int), displayID: UInt32,
                                      includePointer: Bool) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        applyColorSpace(of: displayID, to: configuration)
        configuration.width = pixels.width
        configuration.height = pixels.height
        configuration.scalesToFit = false
        configuration.showsCursor = includePointer
        configuration.captureResolution = .best
        configuration.ignoreShadowsDisplay = false
        return configuration
    }

    /// Captures in the display's own gamut. Without this, colours on a wide-gamut (P3) display
    /// can be squeezed into sRGB and look duller than on screen.
    private static func applyColorSpace(of displayID: UInt32, to configuration: SCStreamConfiguration) {
        // ScreenCaptureKit only accepts a few named spaces, so map the display's ICC profile onto
        // the closest one rather than passing its (usually unnamed) profile through.
        let wideGamut = CGDisplayCopyColorSpace(displayID).isWideGamutRGB
        configuration.colorSpaceName = wideGamut ? CGColorSpace.displayP3 : CGColorSpace.sRGB
    }
}

extension NSScreen {
    /// The CoreGraphics display ID backing this screen.
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
