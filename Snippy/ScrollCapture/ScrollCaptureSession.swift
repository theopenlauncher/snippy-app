// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SnippyCore

/// How a scrolling capture ended.
enum ScrollCaptureOutcome {
    case finished(CapturedImage)
    case cancelled
    case failed(Error)
}

/// One scrolling capture of a region (ARCHITECTURE.md §3.2).
///
/// The region is captured over and over while its content scrolls, and `ScrollStitcher` keeps the
/// rows each frame reveals. With Accessibility allowed, Snippy scrolls by posting scroll-wheel
/// events and stops at the end of the content; without it (or if automatic scrolling is off in
/// Settings), the user scrolls and Snippy follows.
///
/// Snippy never activates: the app being captured stays frontmost. Return or Esc (grabbed
/// system-wide for the session), the Done button or the shortcut again finish and keep the image;
/// Cancel throws it away.
final class ScrollCaptureSession {

    enum Mode { case automatic, manual }

    let region: CGRect
    let display: DisplayDescriptor
    let mode: Mode

    private let maxPixels: Int
    private let captureService: ScreenCaptureService
    private let hotkeys: HotkeyCenter
    private let permissions: PermissionsService
    private let frontmostAppName: String?

    private let model: ScrollCaptureModel
    private var hud: ScrollCaptureHUD?
    private var hotkeyIDs: [UInt32] = []
    private var task: Task<Void, Never>?
    private var completion: ((ScrollCaptureOutcome) -> Void)?
    private var stopRequested = false

    /// Overlay scroll bars appear at the right edge while content scrolls; they're left out when
    /// comparing frames.
    private static let scrollBarPoints: CGFloat = 16

    init(region: CGRect, display: DisplayDescriptor, mode: Mode, maxPixels: Int,
         environment: AppEnvironment) {
        self.region = region
        self.display = display
        self.mode = mode
        self.maxPixels = maxPixels
        captureService = environment.captureService
        hotkeys = environment.hotkeys
        permissions = environment.permissions
        frontmostAppName = NSWorkspace.shared.frontmostApplication?.localizedName
        model = ScrollCaptureModel(mode: mode, canEnableAutomatic: !environment.permissions.accessibilityGranted)
    }

    // MARK: - Lifecycle

    func start(completion: @escaping (ScrollCaptureOutcome) -> Void) {
        self.completion = completion
        let hud = ScrollCaptureHUD(region: region, display: display, model: model,
                                   onDone: { [weak self] in self?.finish() },
                                   onCancel: { [weak self] in self?.cancel() },
                                   onEnableAutomatic: { [weak self] in self?.permissions.requestAccessibility() })
        hud.show()
        self.hud = hud

        for key in [KeyCodes.returnKey, KeyCodes.keypadEnter, KeyCodes.escape] {
            if let id = hotkeys.registerTemporary(KeyCombo(keyCode: key, modifiers: []), action: { [weak self] in
                self?.finish()
            }) {
                hotkeyIDs.append(id)
            }
        }
        task = Task { await run() }
    }

    /// Stops and keeps what's been captured so far.
    func finish() {
        guard completion != nil else { return }
        stopRequested = true
        model.status = .finishing
    }

    /// Stops and discards everything.
    func cancel() {
        task?.cancel()
        end(.cancelled)
    }

    private func end(_ outcome: ScrollCaptureOutcome) {
        guard let completion else { return }
        self.completion = nil
        hotkeyIDs.forEach(hotkeys.unregisterTemporary)
        hotkeyIDs.removeAll()
        hud?.close()
        hud = nil
        completion(outcome)
    }

    // MARK: - Capture loop

    private func run() async {
        do {
            // Let the overlay and the HUD's first frame settle before the first capture.
            try await Task.sleep(for: .milliseconds(120))
            let source = try await captureService.frameSource(for: region, on: display)
            let first = try await source.capture()
            let ignored = Int((Self.scrollBarPoints * display.scale).rounded())
            guard var stitcher = ScrollStitcher(firstFrame: first, maxHeight: maxPixels,
                                                ignoredTrailingColumns: ignored) else {
                throw CaptureError.noDisplay
            }
            update(from: stitcher)

            switch mode {
            case .automatic: try await scrollAutomatically(source: source, stitcher: &stitcher)
            case .manual: try await followUser(source: source, stitcher: &stitcher)
            }
            try Task.checkCancellation()

            model.status = .finishing
            let finished = stitcher
            let image = await Task.detached(priority: .userInitiated) { finished.makeImage() }.value
            guard let image else { throw CaptureError.noDisplay }
            let capture = CapturedImage(image: image,
                                        scale: CGFloat(image.width) / max(region.width, 1),
                                        sourceRect: region,
                                        displayID: display.id,
                                        kind: .scrolling,
                                        frontmostAppName: frontmostAppName)
            end(.finished(capture))
        } catch is CancellationError {
            end(.cancelled)
        } catch {
            end(.failed(error))
        }
    }

    /// Scrolls by posting scroll-wheel events, about half the visible height at a time, until
    /// nothing moves any more, the size limit is reached or the user stops it.
    private func scrollAutomatically(source: ScreenCaptureService.RegionFrameSource,
                                     stitcher: inout ScrollStitcher) async throws {
        model.status = .scrolling
        // Scroll events go to whatever is under the pointer. The middle of the region is most likely
        // the content; if nothing scrolls there (a sidebar, a gap between panes), try elsewhere.
        let primaryHeight = ScreenCaptureService.currentLayout().primaryDisplayHeight
        let targets = [(0.5, 0.5), (0.75, 0.5), (0.25, 0.5), (0.5, 0.25)].map { x, y in
            ScreenGeometry.flip(CGPoint(x: region.minX + region.width * x, y: region.minY + region.height * y),
                                primaryDisplayHeight: primaryHeight)
        }
        var targetIndex = 0
        Self.movePointer(to: targets[0])

        var direction = 1
        var triedOtherDirection = false
        var stepFactor = 0.5
        var idle = 0, lost = 0 // in a row

        while !stopRequested {
            try Task.checkCancellation()
            let target = targets[targetIndex]
            let points = max(Int(region.height * stepFactor), 20)
            await Self.postScroll(points: points * direction, at: target)
            let (frame, signature) = try await settledFrame(from: source, stitcher: stitcher)
            if stopRequested { break }

            let step = await Self.add(frame, signature: signature,
                                      expected: Int(CGFloat(points) * display.scale), to: &stitcher)
            update(from: stitcher)
            switch step {
            case .appended:
                idle = 0
                lost = 0
            case .unchanged where stitcher.hasScrolled:
                // The end, unless the app is slow or still loading more: give it a little longer.
                idle += 1
                if idle >= 3 { return }
                try await Task.sleep(for: .milliseconds(250))
                Self.movePointer(to: target) // the user may have moved it away
            case .unchanged:
                if targetIndex + 1 < targets.count {
                    targetIndex += 1
                } else if !triedOtherDirection {
                    // Some setups invert synthetic scroll events, which do nothing at the top.
                    triedOtherDirection = true
                    direction = -direction
                    targetIndex = 0
                } else {
                    return // nothing here scrolls
                }
                Self.movePointer(to: targets[targetIndex])
            case .reversed where !stitcher.hasScrolled && lost == 0:
                // The content moved up: put it back.
                await Self.postScroll(points: -points * direction, at: target)
                // Up was the second thing tried, so it was already at the end.
                if triedOtherDirection { return }
                // Otherwise scroll events are inverted.
                triedOtherDirection = true
                direction = -direction
            case .reversed:
                // Still above the last good frame (after going back, below). Keep going down.
                lost += 1
                if lost >= 6 { return }
            case .lost:
                // Too far for the frames to overlap, or too much changed. Go back, and take
                // smaller steps from now on.
                lost += 1
                if lost >= 6 { return }
                stepFactor = max(stepFactor / 2, 0.1)
                await Self.postScroll(points: -points * direction, at: target)
            case .reachedLimit:
                model.status = .reachedLimit
                return
            }
        }
    }

    /// Captures many times a second while the user scrolls.
    private func followUser(source: ScreenCaptureService.RegionFrameSource,
                            stitcher: inout ScrollStitcher) async throws {
        model.status = .waitingForUser
        while !stopRequested {
            try await Task.sleep(for: .milliseconds(40))
            try Task.checkCancellation()
            if stopRequested { break }
            let frame = try await source.capture()
            let step = await Self.add(frame, signature: nil, expected: nil, to: &stitcher)
            update(from: stitcher)
            switch step {
            case .appended: model.status = .following
            case .unchanged, .reversed: break // scrolling back up a little is fine
            case .lost: model.status = .lostTrack
            case .reachedLimit:
                model.status = .reachedLimit
                return
            }
        }
    }

    /// Waits for scrolling (and any smooth-scroll animation) to come to rest, then returns that
    /// frame and its signature.
    private func settledFrame(from source: ScreenCaptureService.RegionFrameSource,
                              stitcher: ScrollStitcher) async throws -> (CGImage, RowSignature?) {
        try await Task.sleep(for: .milliseconds(140))
        var frame = try await source.capture()
        var signature = await Self.signature(of: frame, using: stitcher)
        for _ in 0..<4 {
            try await Task.sleep(for: .milliseconds(70))
            let next = try await source.capture()
            let nextSignature = await Self.signature(of: next, using: stitcher)
            if let nextSignature, let signature, nextSignature.changedFraction(from: signature) < 0.01 {
                return (next, nextSignature)
            }
            frame = next
            signature = nextSignature
        }
        return (frame, signature)
    }

    private func update(from stitcher: ScrollStitcher) {
        model.pointSize = CGSize(width: CGFloat(stitcher.width) / display.scale,
                                 height: CGFloat(stitcher.height) / display.scale)
    }

    // MARK: - Background work

    /// Hashing and matching a frame takes a few milliseconds per megapixel; keep it off the main thread.
    private static func add(_ frame: CGImage, signature: RowSignature?, expected: Int?,
                            to stitcher: inout ScrollStitcher) async -> ScrollStitcher.Step {
        let current = stitcher
        let (updated, step) = await Task.detached(priority: .userInitiated) {
            var copy = current
            let step = copy.add(frame, signature: signature, expectedOffset: expected)
            return (copy, step)
        }.value
        stitcher = updated
        return step
    }

    private static func signature(of frame: CGImage, using stitcher: ScrollStitcher) async -> RowSignature? {
        await Task.detached(priority: .userInitiated) { stitcher.signature(of: frame) }.value
    }

    private static func movePointer(to location: CGPoint) {
        CGWarpMouseCursorPosition(location)
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    /// Posts pixel-precise scroll events, split into a few smaller ones the way a trackpad sends
    /// them (some apps clamp single large deltas). Positive `points` scroll down.
    private static func postScroll(points: Int, at location: CGPoint) async {
        let chunks = 6
        var remaining = points
        for index in 0..<chunks {
            let amount = remaining / (chunks - index)
            remaining -= amount
            guard amount != 0,
                  let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                      wheel1: Int32(-amount), wheel2: 0, wheel3: 0) else { continue }
            event.location = location
            event.flags = [] // a held Shift or Command would scroll sideways or zoom
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.post(tap: .cghidEventTap)
            try? await Task.sleep(for: .milliseconds(12))
        }
    }
}
