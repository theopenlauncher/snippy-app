// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Carbon.HIToolbox
import SnippyCore

/// What the user chose in the overlay.
enum OverlayResult {
    case area(CGRect)
    case window(WindowInfo)
    case cancelled
}

/// One capture-selection session over frozen images of every display (ARCHITECTURE.md §3, D8).
///
/// Owns one borderless, non-activating panel per display. The panels never activate Snippy, so the
/// app underneath keeps its active title bar and nothing reflows while you select. All selection
/// state lives here in global Cocoa points; each panel draws the part that falls on its display.
final class OverlayController {

    enum Mode { case area, window }

    let snapshots: [DisplaySnapshot]
    let layout: DisplayLayout
    let windows: [WindowInfo]

    private(set) var mode: Mode
    private(set) var selection = AreaSelection()
    /// Where the (possibly slowed-down) pointer is, in global points.
    private(set) var pointer: CGPoint
    private(set) var lensEnabled: Bool
    private(set) var zoomHeld = false
    let hintsEnabled: Bool
    private(set) var precisionActive = false

    private let preferences: Preferences
    private let snapsToWindows: Bool
    private var panels: [OverlayPanel] = []
    private var completion: ((OverlayResult) -> Void)?
    private var screenObserver: NSObjectProtocol?

    init(snapshots: [DisplaySnapshot], layout: DisplayLayout, windows: [WindowInfo],
         mode: Mode, preferences: Preferences) {
        self.snapshots = snapshots
        self.layout = layout
        self.windows = windows
        self.mode = mode
        self.preferences = preferences
        lensEnabled = preferences.overlayShowsLens
        hintsEnabled = preferences.overlayShowsHints
        snapsToWindows = preferences.overlaySnapsToWindows
        pointer = NSEvent.mouseLocation
    }

    // MARK: - Lifecycle

    func begin(completion: @escaping (OverlayResult) -> Void) {
        self.completion = completion
        let screensByID = Dictionary(NSScreen.screens.compactMap { s in s.displayID.map { ($0, s) } },
                                     uniquingKeysWith: { first, _ in first })
        for snapshot in snapshots {
            let frame = screensByID[snapshot.display.id]?.frame ?? snapshot.display.frame
            let panel = OverlayPanel(snapshot: snapshot, frame: frame, controller: self)
            panels.append(panel)
        }
        panels.forEach { $0.orderFrontRegardless() }
        keyPanel(for: pointer)?.makeKey()
        NSCursor.crosshair.set()

        // The frozen images no longer match the screens if displays change mid-selection.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish(.cancelled) }
        }
        redraw()
    }

    private func finish(_ result: OverlayResult) {
        guard let completion else { return }
        self.completion = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
        NSCursor.arrow.set()
        // Let the panels disappear before anything else (like a window capture) runs.
        DispatchQueue.main.async { completion(result) }
    }

    // MARK: - Derived state

    /// The window under the pointer, in window-picking mode.
    var hoveredWindow: WindowInfo? {
        mode == .window ? SelectionMath.window(at: pointer, in: windows) : nil
    }

    var lensVisible: Bool { (lensEnabled || zoomHeld) && mode == .area }

    func display(at point: CGPoint) -> DisplayDescriptor? {
        ScreenGeometry.display(containing: point, in: layout.displays)
    }

    private func scale(at point: CGPoint) -> CGFloat { display(at: point)?.scale ?? 1 }

    private func keyPanel(for point: CGPoint) -> OverlayPanel? {
        let id = display(at: point)?.id
        return panels.first { $0.snapshot.display.id == id } ?? panels.first
    }

    // MARK: - Mouse

    func mouseMoved(to location: CGPoint, delta: CGVector, modifiers: NSEvent.ModifierFlags) {
        movePointer(actual: location, delta: delta, modifiers: modifiers)
        // Keep keyboard focus on the display being worked on.
        if let panel = keyPanel(for: pointer), !panel.isKeyWindow { panel.makeKey() }
        updateCorner(snap: true)
    }

    func mouseDown(at location: CGPoint, modifiers: NSEvent.ModifierFlags, clickCount: Int) {
        if !modifiers.contains(.command) { pointer = location }
        switch mode {
        case .window:
            if let window = hoveredWindow { finish(.window(window)) }
        case .area:
            let start = snapped(pointer, toWindows: true)
            selection = AreaSelection(anchor: start, current: start, constrainSquare: modifiers.contains(.shift))
            redraw()
        }
    }

    func mouseUp(modifiers: NSEvent.ModifierFlags) {
        guard mode == .area, selection.isDragging else { return }
        if SelectionMath.isUsable(selection.rect), let rect = selection.rect {
            finish(.area(rect))
        } else {
            // A click without a drag: start over.
            selection = AreaSelection(current: pointer)
            redraw()
        }
    }

    func cancel() { finish(.cancelled) }

    // MARK: - Keyboard

    /// Returns `true` when the key was handled.
    func keyDown(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, isRepeat: Bool) -> Bool {
        let step = modifiers.contains(.shift) ? 10 : 1
        switch Int(keyCode) {
        case kVK_Escape:
            finish(.cancelled)
        case kVK_Space:
            guard !isRepeat, !selection.isDragging else { return true }
            mode = mode == .area ? .window : .area
            redraw()
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if mode == .window, let window = hoveredWindow { finish(.window(window)) }
        case kVK_ANSI_L:
            guard !isRepeat else { return true }
            lensEnabled.toggle()
            preferences.overlayShowsLens = lensEnabled
            redraw()
        case kVK_ANSI_Z:
            if !zoomHeld { zoomHeld = true; redraw() }
        case kVK_LeftArrow, kVK_ANSI_A: nudge(dx: -step, dy: 0)
        case kVK_RightArrow, kVK_ANSI_D: nudge(dx: step, dy: 0)
        case kVK_UpArrow, kVK_ANSI_W: nudge(dx: 0, dy: step)
        case kVK_DownArrow, kVK_ANSI_S: nudge(dx: 0, dy: -step)
        default:
            return false
        }
        return true
    }

    func keyUp(keyCode: UInt16) {
        if Int(keyCode) == kVK_ANSI_Z, zoomHeld {
            zoomHeld = false
            redraw()
        }
    }

    func flagsChanged(_ modifiers: NSEvent.ModifierFlags) {
        selection.constrainSquare = modifiers.contains(.shift)
        // No warp needed when ⌘ is released: the system cursor is warped onto the slowed pointer
        // on every move, so the two never drift apart.
        precisionActive = modifiers.contains(.command)
        redraw()
    }

    // MARK: - Pointer

    private func movePointer(actual: CGPoint, delta: CGVector, modifiers: NSEvent.ModifierFlags) {
        precisionActive = modifiers.contains(.command)
        if precisionActive {
            pointer = SelectionMath.clamp(SelectionMath.precisionMove(pointer, delta: delta), to: layout.displays)
            warpCursor(to: pointer)
        } else {
            pointer = actual
        }
    }

    /// Moves the pointer by whole pixels and the system cursor with it.
    private func nudge(dx: Int, dy: Int) {
        pointer = SelectionMath.clamp(SelectionMath.nudge(pointer, dx: dx, dy: dy, scale: scale(at: pointer)),
                                      to: layout.displays)
        warpCursor(to: pointer)
        updateCorner(snap: false)
    }

    private func updateCorner(snap: Bool) {
        if selection.isDragging {
            selection.current = snapped(pointer, toWindows: snap)
        }
        redraw()
    }

    /// Rounds to the pixel grid and, unless precision mode is on, snaps to nearby window edges.
    private func snapped(_ point: CGPoint, toWindows: Bool) -> CGPoint {
        var result = SelectionMath.snapToPixelGrid(point, scale: scale(at: point))
        if toWindows, snapsToWindows, !precisionActive, mode == .area {
            result = SelectionMath.snap(result, toEdgesOf: windows.map(\.frame))
        }
        return result
    }

    private func warpCursor(to point: CGPoint) {
        let quartz = ScreenGeometry.flip(point, primaryDisplayHeight: layout.primaryDisplayHeight)
        CGWarpMouseCursorPosition(quartz)
        // Re-associate immediately so the warp doesn't freeze the pointer for a quarter second.
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    private func redraw() {
        panels.forEach { $0.canvas.needsDisplay = true }
    }
}
