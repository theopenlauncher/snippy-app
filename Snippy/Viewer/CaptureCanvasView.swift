// SPDX-License-Identifier: GPL-3.0-or-later
//
// The capture window's document view: shows the screenshot (or, after a cut-out, its two pieces),
// lets the user select the band to cut out, and drag the pieces of the last cut apart.

import AppKit
import SnippyCore

/// The shapes the cut-out tool selects.
enum CutOutTool {
    /// A rectangle; hold Shift for a square.
    case rectangle
    /// A freehand lasso.
    case freeform
}

/// What the canvas shows.
enum CanvasContent {
    /// One image.
    case image(CGImage)
    /// The two pieces of the last cut, `gap` pixels further apart than they can be.
    case split(CutOut.Split, gap: Int)

    /// The image as it would be exported.
    var flattened: CGImage? {
        switch self {
        case .image(let image): image
        case .split(let split, let gap): split.joined(gap: gap)
        }
    }

    var pixelSize: CGSize {
        switch self {
        case .image(let image): CGSize(width: image.width, height: image.height)
        case .split(let split, let gap): CGSize(width: split.width, height: split.height(gap: gap))
        }
    }
}

final class CaptureCanvasView: NSView {

    /// Image pixels per canvas point.
    let scale: CGFloat
    /// Drag-out for the whole image, offered by the canvas when it shows a single image and no tool is active.
    var dragExport: DragExport? { didSet { updatePieceInteraction() } }
    /// A drag-out landed in another app.
    var onDropped: (() -> Void)?
    /// The selection appeared or went away.
    var onSelectionChanged: ((Bool) -> Void)?
    /// Return was pressed with a selection.
    var onApply: (() -> Void)?
    /// Esc was pressed with no selection while a tool was active.
    var onExitTool: (() -> Void)?
    /// The pieces were dragged; called once when the drag ends, with the new gap in pixels.
    var onGapChanged: ((Int) -> Void)?
    /// The pointer moved onto a pixel of a different color (`nil` over a transparent area).
    var onHoverColor: ((PixelColor?) -> Void)?
    /// Tab was pressed: copy the color under the pointer.
    var onCopyColor: (() -> Void)?

    /// The active cut-out tool, if any. Changing it clears the selection.
    var tool: CutOutTool? {
        didSet {
            clearSelection()
            updatePieceInteraction()
            window?.invalidateCursorRects(for: self)
        }
    }

    /// The selected shape in canvas points (top-left origin), or empty.
    private(set) var selection: [CGPoint] = []

    private var content: CanvasContent?
    private var pieceViews: [PixelImageView] = []
    private let overlay = CutSelectionOverlay()
    private var magnification: CGFloat = 1
    private var backingScale: CGFloat = 2

    private var anchor: CGPoint?
    private var pieceDrag: (start: NSPoint, gap: Int, movesBottom: Bool)?
    /// The color under the pointer, as last reported through `onHoverColor`.
    private var hoverColor: PixelColor?

    init(scale: CGFloat) {
        self.scale = max(scale, 1)
        super.init(frame: .zero)
        overlay.autoresizingMask = [.width, .height]
        addSubview(overlay)
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // Not flipped, like the pieces inside it, so their layer contents keep the same orientation
    // as in a plain image view. Selections and piece positions use top-left coordinates
    // (see `topLeft(_:)`); the overlay is flipped to match.
    override var acceptsFirstResponder: Bool { true }

    /// `point` (in this view) measured from the top-left corner, y down.
    private func topLeft(_ point: NSPoint) -> CGPoint {
        CGPoint(x: point.x, y: bounds.height - point.y)
    }

    /// Places a piece whose top-left corner is at `y` (top-left coordinates).
    private func place(_ view: NSView, top y: CGFloat) {
        view.setFrameOrigin(NSPoint(x: 0, y: bounds.height - y - view.frame.height))
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { tool != nil }

    // MARK: - Content

    func show(_ content: CanvasContent) {
        self.content = content
        pieceViews.forEach { $0.removeFromSuperview() }
        pieceViews = []
        switch content {
        case .image(let image):
            pieceViews = [makePieceView(image)]
        case .split(let split, _):
            pieceViews = [split.top, split.bottom].compactMap { $0 }.map(makePieceView)
        }
        for view in pieceViews { addSubview(view, positioned: .below, relativeTo: overlay) }
        clearSelection()
        layoutPieces()
        updatePieceInteraction()
        updateRendering(magnification: magnification, backingScale: backingScale)
    }

    private func makePieceView(_ image: CGImage) -> PixelImageView {
        let view = PixelImageView(image: image, pointSize: CGSize(width: CGFloat(image.width) / scale,
                                                                   height: CGFloat(image.height) / scale))
        view.onDropped = { [weak self] in self?.onDropped?() }
        return view
    }

    /// Places the pieces for the current gap and sizes the canvas around them.
    private func layoutPieces() {
        guard let content else { return }
        let size = content.pixelSize
        setFrameSize(NSSize(width: size.width / scale, height: size.height / scale))
        overlay.frame = bounds
        if let first = pieceViews.first { place(first, top: 0) } // the top piece, or the only image
        if case .split(let split, let gap) = content, split.bottom != nil, let bottomView = pieceViews.last {
            place(bottomView, top: CGFloat(split.bottomY(gap: gap)) / scale)
        }
    }

    private var isSplit: Bool {
        if case .split(let split, _) = content { return split.hasTwoPieces }
        return false
    }

    private func updatePieceInteraction() {
        // Only a single, untouched image drags out from the canvas; with a tool active or a
        // split, the canvas handles the mouse itself.
        let offersDragOut = tool == nil && !isSplit
        for view in pieceViews { view.dragExport = offersDragOut ? dragExport : nil }
        window?.invalidateCursorRects(for: self)
    }

    func updateRendering(magnification: CGFloat, backingScale: CGFloat) {
        self.magnification = magnification
        self.backingScale = backingScale
        overlay.magnification = magnification
        for view in pieceViews { view.updateRendering(magnification: magnification, backingScale: backingScale) }
    }

    // MARK: - Mouse

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return (tool != nil || isSplit) ? self : hit
    }

    override func resetCursorRects() {
        if tool != nil {
            addCursorRect(visibleRect, cursor: .crosshair)
        } else if isSplit {
            addCursorRect(visibleRect, cursor: .resizeUpDown)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        sampleColor(at: event)
    }

    /// Reports the color of the image pixel under the pointer, if it changed. Outside the image
    /// the last color stays, so it can still be copied after moving away.
    private func sampleColor(at event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let piece = pieceViews.first(where: { $0.frame.contains(point) }) else { return }
        let local = piece.convert(point, from: self)
        let image = piece.image
        let pixelsPerPoint = CGFloat(image.width) / max(piece.frame.width, 1)
        let x = min(image.width - 1, Int(local.x * pixelsPerPoint))
        let y = min(image.height - 1, Int((piece.bounds.height - local.y) * pixelsPerPoint))
        let color = ColorSampler.color(in: image, x: x, y: y)
        guard color != hoverColor else { return }
        hoverColor = color
        onHoverColor?(color)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = topLeft(convert(event.locationInWindow, from: nil))
        if tool != nil {
            anchor = point
            setSelection(tool == .freeform ? [point] : [])
        } else if case .split(let split, let gap) = content, split.hasTwoPieces {
            // Below the bottom piece's top edge moves the bottom piece down; above it, the top piece up.
            let movesBottom = point.y >= CGFloat(split.bottomY(gap: gap)) / scale
            pieceDrag = (event.locationInWindow, gap, movesBottom)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        sampleColor(at: event)
        if let anchor, let tool {
            autoscroll(with: event)
            let point = topLeft(convert(event.locationInWindow, from: nil))
            switch tool {
            case .rectangle:
                var dx = point.x - anchor.x
                var dy = point.y - anchor.y
                if event.modifierFlags.contains(.shift) {
                    let side = max(abs(dx), abs(dy))
                    dx = dx < 0 ? -side : side
                    dy = dy < 0 ? -side : side
                }
                let rect = CGRect(x: anchor.x, y: anchor.y, width: dx, height: dy).standardized
                setSelection([CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                              CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)])
            case .freeform:
                // Skip points closer than ~2 screen points to the last one.
                if let last = selection.last, hypot(point.x - last.x, point.y - last.y) * magnification < 2 { return }
                setSelection(selection + [point])
            }
        } else if let drag = pieceDrag, case .split(let split, _) = content {
            // Window points to image pixels; vertical only.
            let delta = (drag.start.y - event.locationInWindow.y) / max(magnification, 0.0001) * scale
            let gap = max(0, drag.gap + Int((drag.movesBottom ? delta : -delta).rounded()))
            content = .split(split, gap: gap)
            layoutPieces()
        }
    }

    override func mouseUp(with event: NSEvent) {
        if anchor != nil {
            anchor = nil
            // A click, or a sliver, is not a selection.
            let box = selection.isEmpty ? .zero : boundingBox(selection)
            if selection.count < (tool == .freeform ? 3 : 4)
                || box.width * magnification < 2 || box.height * magnification < 2 {
                clearSelection()
            }
        } else if let drag = pieceDrag {
            pieceDrag = nil
            if case .split(_, let gap) = content, gap != drag.gap { onGapChanged?(gap) }
        }
    }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        let isReturn = event.keyCode == 36 || event.keyCode == 76 // Return, keypad Enter
        let isTab = event.keyCode == 48
            && event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty
        if isReturn, !selection.isEmpty {
            onApply?()
        } else if isTab {
            onCopyColor?()
        } else {
            super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        if !selection.isEmpty {
            clearSelection()
        } else if tool != nil {
            onExitTool?()
        } else {
            super.cancelOperation(sender)
        }
    }

    // MARK: - Selection

    func clearSelection() {
        anchor = nil
        setSelection([])
    }

    private func setSelection(_ points: [CGPoint]) {
        let hadSelection = !selection.isEmpty
        selection = points
        overlay.shape = points
        // The preview band, sampled per canvas point.
        overlay.band = points.count >= 3
            ? CutOut.band(removing: points, columns: Int(bounds.width.rounded(.up)), height: Int(bounds.height.rounded(.up)))
            : nil
        if hadSelection != !points.isEmpty { onSelectionChanged?(!points.isEmpty) }
    }

    private func boundingBox(_ points: [CGPoint]) -> CGRect {
        let xs = points.map(\.x), ys = points.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }
}

/// Draws the cut-out preview: the full-width band that will be removed, and the shape the user drew.
private final class CutSelectionOverlay: NSView {

    var shape: [CGPoint] = [] { didSet { needsDisplay = true } }
    var band: CutOut.Band? { didSet { needsDisplay = true } }
    var magnification: CGFloat = 1 { didSet { if oldValue != magnification { needsDisplay = true } } }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let lineWidth = 1 / max(magnification, 0.0001)

        if let band {
            // Upper edge left to right, then the lower edge back.
            let path = NSBezierPath()
            path.move(to: NSPoint(x: 0, y: CGFloat(band.upper[0])))
            for (x, y) in band.upper.enumerated() {
                path.line(to: NSPoint(x: CGFloat(x), y: CGFloat(y)))
                path.line(to: NSPoint(x: CGFloat(x + 1), y: CGFloat(y)))
            }
            for (x, y) in band.lower.enumerated().reversed() {
                path.line(to: NSPoint(x: CGFloat(x + 1), y: CGFloat(y)))
                path.line(to: NSPoint(x: CGFloat(x), y: CGFloat(y)))
            }
            path.close()
            NSColor.systemRed.withAlphaComponent(0.28).setFill()
            path.fill()
            NSColor.systemRed.setStroke()
            path.lineWidth = lineWidth
            path.stroke()
        }

        guard shape.count >= 2 else { return }
        let outline = NSBezierPath()
        outline.move(to: shape[0])
        shape.dropFirst().forEach { outline.line(to: $0) }
        outline.close()
        outline.lineWidth = lineWidth
        NSColor.white.setStroke()
        outline.stroke()
        let dash = [4 * lineWidth, 4 * lineWidth]
        outline.setLineDash(dash, count: 2, phase: 0)
        NSColor.black.setStroke()
        outline.stroke()
    }
}
