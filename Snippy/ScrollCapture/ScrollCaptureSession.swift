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
/// Settings), the user scrolls and Snippy follows, and it also ends by itself at the end.
///
/// Snippy never activates: the app being captured stays frontmost. Return or Esc (grabbed
/// system-wide for the session), the Done button or the shortcut again finish early and keep the
/// image; Cancel throws it away.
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
    /// Automatic mode: how scrolling proceeds, and where its events go (Quartz coordinates).
    private var pacer: AutoScrollPacer?
    private var scrollTarget = CGPoint.zero
    /// Manual mode: notices the end of the content.
    private var endDetector = ManualScrollEndDetector()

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

    /// Scrolls smoothly by posting small scroll-wheel events while capturing and stitching what
    /// comes into view, until the content ends, the size limit is reached or the user stops it.
    /// `AutoScrollPacer` decides how far and how fast, and when it's over.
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
        scrollTarget = targets[0]
        Self.movePointer(to: scrollTarget)

        pacer = AutoScrollPacer(viewportHeight: region.height, spots: targets.count, now: Self.now)
        let scrolling = Task { [weak self] in
            while !Task.isCancelled, let self, !self.stopRequested {
                let points = self.pacer?.nextScroll(now: Self.now) ?? 0
                if points != 0 { Self.postScroll(points: points, at: self.scrollTarget) }
                try? await Task.sleep(for: .milliseconds(8), tolerance: .zero)
            }
        }
        defer { scrolling.cancel() }

        while !stopRequested {
            try Task.checkCancellation()
            let started = Self.now
            pacer?.beginFrame()
            let expected = CGFloat(pacer?.expectedPoints ?? 0) * display.scale
            let frame = try await source.capture()
            if stopRequested { break }
            let step = await Self.add(frame, expected: Int(expected), to: &stitcher)
            update(from: stitcher)
            if step == .reachedLimit {
                model.status = .reachedLimit
                return
            }

            switch pacer?.record(step, now: Self.now) ?? .finish {
            case .keepGoing:
                break
            case .nudge:
                Self.movePointer(to: scrollTarget) // the user may have moved it away
            case .tryNextSpot:
                targetIndex = (targetIndex + 1) % targets.count
                scrollTarget = targets[targetIndex]
                Self.movePointer(to: scrollTarget)
            case .putBack(let points):
                scrolling.cancel()
                Self.postScroll(points: points, at: scrollTarget)
                return
            case .finish:
                scrolling.cancel()
                stitcher.trimOverscroll(restingFrame: try await source.capture())
                return
            }
            try await Self.waitForNextFrame(since: started)
        }
    }

    /// Captures many times a second while the user scrolls, until they reach the end or stop it.
    private func followUser(source: ScreenCaptureService.RegionFrameSource,
                            stitcher: inout ScrollStitcher) async throws {
        model.status = .waitingForUser
        endDetector = ManualScrollEndDetector()
        // Watching other apps' scroll events needs no permission.
        let monitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, self.region.contains(NSEvent.mouseLocation) else { return }
            // Positive deltas scroll up; mouse wheels report lines instead of points.
            let points = -event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 10)
            self.endDetector.userScrolled(points: points, now: Self.now)
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }

        while !stopRequested {
            try Task.checkCancellation()
            let started = Self.now
            let frame = try await source.capture()
            if stopRequested { break }
            let step = await Self.add(frame, expected: nil, to: &stitcher)
            update(from: stitcher)
            switch step {
            case .appended: model.status = .following
            case .unchanged, .disturbed, .reversed: break // scrolling back up a little is fine
            case .lost: model.status = .lostTrack
            case .reachedLimit:
                model.status = .reachedLimit
                return
            }
            if endDetector.record(step, now: Self.now) {
                stitcher.trimOverscroll(restingFrame: frame)
                return
            }
            try await Self.waitForNextFrame(since: started)
        }
    }

    private func update(from stitcher: ScrollStitcher) {
        model.pointSize = CGSize(width: CGFloat(stitcher.width) / display.scale,
                                 height: CGFloat(stitcher.height) / display.scale)
    }

    // MARK: - Background work

    /// Profiling and matching a frame takes a few milliseconds per megapixel; keep it off the main thread.
    private static func add(_ frame: CGImage, expected: Int?, to stitcher: inout ScrollStitcher) async -> ScrollStitcher.Step {
        let current = stitcher
        let (updated, step) = await Task.detached(priority: .userInitiated) {
            var copy = current
            let step = copy.add(frame, expectedOffset: expected)
            return (copy, step)
        }.value
        stitcher = updated
        return step
    }

    /// Seconds, unaffected by clock changes.
    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// At most about 40 frames a second: more only costs energy.
    private static func waitForNextFrame(since start: TimeInterval) async throws {
        let remaining = 0.025 - (now - start)
        if remaining > 0 { try await Task.sleep(for: .seconds(remaining)) }
    }

    private static func movePointer(to location: CGPoint) {
        CGWarpMouseCursorPosition(location)
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    /// Posts one pixel-precise scroll event, like those a trackpad sends. Positive `points` scroll down.
    private static func postScroll(points: Int, at location: CGPoint) {
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                  wheel1: Int32(-points), wheel2: 0, wheel3: 0) else { return }
        event.location = location
        event.flags = [] // a held Shift or Command would scroll sideways or zoom
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.post(tap: .cghidEventTap)
    }
}
