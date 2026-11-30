// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import QuartzCore
import SnippyCore
import SnippyDesign

/// A borderless, non-activating panel covering one display with its frozen image.
///
/// * `.screenSaver` level puts it above the menu bar and Dock.
/// * `.canJoinAllSpaces` + `.fullScreenAuxiliary` let it appear on the current Space, including
///   over fullscreen apps, without switching Spaces.
/// * Non-activating: it can become key (to receive Esc, Space, arrows…) without activating
///   Snippy, so the app being captured stays frontmost.
final class OverlayPanel: NSPanel {

    let snapshot: DisplaySnapshot
    let canvas: OverlayCanvasView

    init(snapshot: DisplaySnapshot, frame: CGRect, controller: OverlayController) {
        self.snapshot = snapshot
        canvas = OverlayCanvasView(frame: CGRect(origin: .zero, size: frame.size),
                                   snapshot: snapshot, controller: controller)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        acceptsMouseMovedEvents = true
        animationBehavior = .none
        becomesKeyOnlyIfNeeded = false
        // Don't set `isFloatingPanel`: its setter resets `level` to `.floating`, which sits below
        // the menu bar and Dock, so they would draw over the overlay (and hide the hint bar).
        setAccessibilityLabel("Screenshot selection")

        let container = NSView(frame: canvas.frame)
        container.wantsLayer = true
        let imageLayer = CALayer()
        imageLayer.frame = container.bounds
        imageLayer.contents = snapshot.image
        imageLayer.contentsGravity = .resize
        imageLayer.contentsScale = snapshot.display.scale
        imageLayer.magnificationFilter = .nearest
        imageLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        container.layer?.addSublayer(imageLayer)
        canvas.autoresizingMask = [.width, .height]
        container.addSubview(canvas)
        contentView = container
        setFrame(frame, display: false)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Don't let AppKit push the panel below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Draws the selection UI over the frozen image and forwards input to the controller.
final class OverlayCanvasView: NSView {

    private let snapshot: DisplaySnapshot
    // Weak: the session ends (and is released) while AppKit may still hold the panel briefly.
    private weak var controller: OverlayController?

    private var display: DisplayDescriptor { snapshot.display }

    init(frame: CGRect, snapshot: DisplaySnapshot, controller: OverlayController) {
        self.snapshot = snapshot
        self.controller = controller
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        // `.activeAlways`: Snippy isn't the active app while the overlay is up.
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func cursorUpdate(with event: NSEvent) { OverlayCursor.reassert() }

    // MARK: - Coordinates

    private func global(_ event: NSEvent) -> CGPoint {
        guard let window else { return NSEvent.mouseLocation }
        return window.convertPoint(toScreen: event.locationInWindow)
    }

    private func local(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - display.frame.minX, y: point.y - display.frame.minY)
    }

    private func local(_ rect: CGRect) -> CGRect {
        rect.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
    }

    // MARK: - Events

    override func mouseMoved(with event: NSEvent) {
        guard let controller else { return }
        OverlayCursor.reassert()
        controller.mouseMoved(to: global(event), delta: CGVector(dx: event.deltaX, dy: -event.deltaY),
                              modifiers: event.modifierFlags)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let controller else { return }
        OverlayCursor.reassert()
        controller.mouseMoved(to: global(event), delta: CGVector(dx: event.deltaX, dy: -event.deltaY),
                              modifiers: event.modifierFlags)
    }

    override func mouseDown(with event: NSEvent) {
        guard let controller else { return }
        OverlayCursor.reassert()
        controller.mouseDown(at: global(event), modifiers: event.modifierFlags, clickCount: event.clickCount)
    }

    override func mouseUp(with event: NSEvent) {
        guard let controller else { return }
        controller.mouseUp(modifiers: event.modifierFlags)
    }

    override func rightMouseDown(with event: NSEvent) { controller?.cancel() }

    override func keyDown(with event: NSEvent) {
        guard let controller else { return }
        if !controller.keyDown(keyCode: event.keyCode, modifiers: event.modifierFlags, isRepeat: event.isARepeat) {
            super.keyDown(with: event)
        }
    }

    override func keyUp(with event: NSEvent) { controller?.keyUp(keyCode: event.keyCode) }

    override func flagsChanged(with event: NSEvent) {
        OverlayCursor.reassert()
        controller?.flagsChanged(event.modifierFlags)
    }

    // Swallow ⌘-key equivalents (⌘Q, ⌘W…) so they don't reach the main menu mid-selection.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.modifierFlags.contains(.command) else {
            return super.performKeyEquivalent(with: event)
        }
        _ = controller?.keyDown(keyCode: event.keyCode, modifiers: event.modifierFlags, isRepeat: event.isARepeat)
        return true
    }

    // MARK: - Drawing

    private static let dimBeforeSelection = NSColor.black.withAlphaComponent(0.18)
    private static let dimOutsideSelection = NSColor.black.withAlphaComponent(0.42)

    override func draw(_ dirtyRect: NSRect) {
        guard let controller else { return }
        let pointerHere = ScreenGeometry.display(containing: controller.pointer, in: controller.layout.displays)?.id == display.id
        switch controller.mode {
        case .area: drawAreaMode(pointerHere: pointerHere)
        case .window: drawWindowMode(pointerHere: pointerHere)
        }
        if pointerHere {
            if controller.lensVisible { drawLens() }
            if controller.hintsEnabled { drawHintBar() }
        }
    }

    private func drawAreaMode(pointerHere: Bool) {
        guard let controller else { return }
        guard let rect = controller.selection.rect else {
            Self.dimBeforeSelection.setFill()
            bounds.fill()
            if pointerHere { drawCrosshairGuides() }
            return
        }
        let selection = local(rect)
        let dim = NSBezierPath(rect: bounds)
        dim.append(NSBezierPath(rect: selection))
        dim.windingRule = .evenOdd
        Self.dimOutsideSelection.setFill()
        dim.fill()

        guard selection.intersects(bounds) else { return }
        let border = NSBezierPath(rect: selection.insetBy(dx: -0.5, dy: -0.5))
        border.lineWidth = 1
        NSColor.white.withAlphaComponent(0.9).setStroke()
        border.stroke()
        let accent = NSBezierPath(rect: selection.insetBy(dx: -1.5, dy: -1.5))
        accent.lineWidth = 1
        SnippyColor.accentNS.setStroke()
        accent.stroke()

        // The size badge goes on the display holding the moving corner.
        if ScreenGeometry.display(containing: controller.selection.current, in: controller.layout.displays)?.id == display.id {
            let size = controller.layout.pixelSize(for: rect)
            var text = "\(size.width) × \(size.height)"
            if controller.selection.constrainSquare { text += "  ⇧ square" }
            if controller.precisionActive { text += "  ⌘ precise" }
            drawBadge(text, near: selection)
        }
    }

    private func drawWindowMode(pointerHere: Bool) {
        guard let controller else { return }
        let dim = NSBezierPath(rect: bounds)
        let hovered = controller.hoveredWindow
        if let hovered { dim.append(NSBezierPath(rect: local(hovered.frame))) }
        dim.windingRule = .evenOdd
        Self.dimOutsideSelection.setFill()
        dim.fill()

        guard let hovered else { return }
        let frame = local(hovered.frame)
        guard frame.intersects(bounds) else { return }
        SnippyColor.accentNS.withAlphaComponent(0.16).setFill()
        frame.fill()
        let border = NSBezierPath(rect: frame.insetBy(dx: 1.5, dy: 1.5))
        border.lineWidth = 3
        SnippyColor.accentNS.setStroke()
        border.stroke()
        if pointerHere {
            let width = Int(hovered.frame.width), height = Int(hovered.frame.height)
            drawBadge("\(hovered.displayName)  ·  \(width) × \(height) pt", near: frame.intersection(bounds), inside: true)
        }
    }

    private func drawCrosshairGuides() {
        guard let controller else { return }
        let p = local(SelectionMath.snapToPixelGrid(controller.pointer, scale: display.scale))
        let path = NSBezierPath()
        path.move(to: CGPoint(x: bounds.minX, y: p.y))
        path.line(to: CGPoint(x: bounds.maxX, y: p.y))
        path.move(to: CGPoint(x: p.x, y: bounds.minY))
        path.line(to: CGPoint(x: p.x, y: bounds.maxY))
        path.lineWidth = 1 / display.scale
        path.setLineDash([4, 4], count: 2, phase: 0)
        NSColor.white.withAlphaComponent(0.55).setStroke()
        path.stroke()
    }

    // MARK: Badge

    private func drawBadge(_ text: String, near rect: CGRect, inside: Bool = false) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let string = NSAttributedString(string: text, attributes: attributes)
        let textSize = string.size()
        let size = CGSize(width: ceil(textSize.width) + 16, height: ceil(textSize.height) + 8)
        var origin: CGPoint
        if inside {
            origin = CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2)
        } else {
            // Below the bottom-right corner; flip inside/above when there's no room.
            origin = CGPoint(x: rect.maxX - size.width, y: rect.minY - size.height - 6)
            if origin.y < bounds.minY + 4 { origin.y = rect.maxY + 6 }
            if origin.y + size.height > bounds.maxY - 4 { origin.y = rect.minY + 6 }
        }
        origin.x = min(max(origin.x, bounds.minX + 4), bounds.maxX - size.width - 4)
        origin.y = min(max(origin.y, bounds.minY + 4), bounds.maxY - size.height - 4)
        let badge = CGRect(origin: origin, size: size)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: badge, xRadius: 6, yRadius: 6).fill()
        string.draw(at: CGPoint(x: badge.minX + 8, y: badge.minY + 4))
    }

    // MARK: Lens

    private func drawLens() {
        guard let controller else { return }
        let zoom = controller.zoomHeld
        let lensSize: CGFloat = zoom ? 264 : 132
        // On-screen points per on-screen point: 10× while Z is held, 5× otherwise.
        let magnification: CGFloat = zoom ? 10 : 5
        let cell = magnification / display.scale // points per image pixel
        var count = Int(ceil(lensSize / cell))
        if count % 2 == 0 { count += 1 }         // odd, so one pixel sits exactly in the middle

        let pixel = DisplayLayout.imagePixel(forGlobal: controller.pointer, on: display)
        let centerX = Int(floor(pixel.x)), centerY = Int(floor(pixel.y))
        let source = CGRect(x: centerX - count / 2, y: centerY - count / 2, width: count, height: count)

        let pointerLocal = local(controller.pointer)
        var origin = CGPoint(x: pointerLocal.x + 24, y: pointerLocal.y - 24 - lensSize)
        if origin.x + lensSize > bounds.maxX - 8 { origin.x = pointerLocal.x - 24 - lensSize }
        if origin.y < bounds.minY + 30 { origin.y = pointerLocal.y + 24 }
        let lens = CGRect(origin: origin, size: CGSize(width: lensSize, height: lensSize))
        let drawn = CGFloat(count) * cell
        let content = CGRect(x: lens.midX - drawn / 2, y: lens.midY - drawn / 2, width: drawn, height: drawn)

        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        let shape = NSBezierPath(roundedRect: lens, xRadius: 12, yRadius: 12)
        NSShadow.lensShadow.set()
        NSColor.black.setFill()
        shape.fill()
        NSShadow().set()
        shape.addClip()
        let imageBounds = CGRect(x: 0, y: 0, width: snapshot.image.width, height: snapshot.image.height)
        let visible = source.intersection(imageBounds)
        if !visible.isNull, let cropped = snapshot.image.cropping(to: visible) {
            // Map the visible part (top-left origin) into the lens (bottom-left origin).
            let dx = (visible.minX - source.minX) * cell
            let dyTop = (visible.minY - source.minY) * cell
            let target = CGRect(x: content.minX + dx,
                                y: content.maxY - dyTop - visible.height * cell,
                                width: visible.width * cell, height: visible.height * cell)
            context.interpolationQuality = .none
            context.draw(cropped, in: target)
        }
        // Centre pixel outline.
        let centre = CGRect(x: content.midX - cell / 2, y: content.midY - cell / 2, width: cell, height: cell)
        let centrePath = NSBezierPath(rect: centre.insetBy(dx: -0.5, dy: -0.5))
        centrePath.lineWidth = 1
        NSColor.white.setStroke()
        centrePath.stroke()
        let outer = NSBezierPath(rect: centre.insetBy(dx: -1.5, dy: -1.5))
        NSColor.black.withAlphaComponent(0.6).setStroke()
        outer.stroke()
        context.restoreGState()

        let ring = NSBezierPath(roundedRect: lens.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12)
        ring.lineWidth = 1
        NSColor.white.withAlphaComponent(0.6).setStroke()
        ring.stroke()

        // Pixel coordinates (from the display's top-left) under the lens.
        let label = zoom ? "\(centerX), \(centerY)  ·  10×" : "\(centerX), \(centerY)"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let string = NSAttributedString(string: label, attributes: attributes)
        let size = string.size()
        let tag = CGRect(x: lens.midX - (size.width + 12) / 2, y: lens.minY - size.height - 10,
                         width: size.width + 12, height: size.height + 4)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: tag, xRadius: 4, yRadius: 4).fill()
        string.draw(at: CGPoint(x: tag.minX + 6, y: tag.minY + 2))
    }

    // MARK: Hint bar

    private func hints(for mode: OverlayController.Mode) -> [(keys: String, label: String)] {
        switch mode {
        case .area:
            [("Drag", "Select"), ("Space", "Window"), ("⇧", "Square"), ("L", "Lens"), ("Z", "Zoom 10×"),
             ("←↑↓→ / WASD", "Nudge 1 px"), ("⌘", "Precise"), ("Esc", "Cancel")]
        case .window:
            [("Click", "Capture window"), ("Space", "Area"), ("Esc", "Cancel")]
        }
    }

    /// A short legend of the overlay's keys — Shottr keeps these hidden; Snippy shows them.
    private func drawHintBar() {
        guard let controller else { return }
        let keyAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.white,
        ]
        let labelAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.white.withAlphaComponent(0.75),
        ]
        let items = hints(for: controller.mode).map { (NSAttributedString(string: $0.keys, attributes: keyAttributes),
                                 NSAttributedString(string: $0.label, attributes: labelAttributes)) }
        let keyPadding: CGFloat = 5, gapKeyLabel: CGFloat = 5, gapItems: CGFloat = 14, height: CGFloat = 30
        let widths = items.map { ceil($0.0.size().width) + keyPadding * 2 + gapKeyLabel + ceil($0.1.size().width) }
        let total = widths.reduce(0, +) + gapItems * CGFloat(max(items.count - 1, 0)) + 24
        guard total < bounds.width - 16 else { return }

        // Bottom centre, or the top when the pointer or selection is down there.
        var bar = CGRect(x: bounds.midX - total / 2, y: bounds.minY + 28, width: total, height: height)
        let pointerLocal = local(controller.pointer)
        let avoid = bar.insetBy(dx: -40, dy: -60)
        let selectionNear = controller.selection.rect.map { local($0).intersects(avoid) } ?? false
        if avoid.contains(pointerLocal) || selectionNear {
            bar.origin.y = bounds.maxY - height - 44
        }

        NSColor.black.withAlphaComponent(0.72).setFill()
        NSBezierPath(roundedRect: bar, xRadius: SnippyRadius.hud, yRadius: SnippyRadius.hud).fill()
        var x = bar.minX + 12
        for (index, item) in items.enumerated() {
            let keySize = item.0.size()
            let keyRect = CGRect(x: x, y: bar.midY - 9, width: ceil(keySize.width) + keyPadding * 2, height: 18)
            NSColor.white.withAlphaComponent(0.16).setFill()
            NSBezierPath(roundedRect: keyRect, xRadius: SnippyRadius.small, yRadius: SnippyRadius.small).fill()
            item.0.draw(at: CGPoint(x: keyRect.minX + keyPadding, y: keyRect.midY - keySize.height / 2))
            let labelSize = item.1.size()
            item.1.draw(at: CGPoint(x: keyRect.maxX + gapKeyLabel, y: bar.midY - labelSize.height / 2))
            x += widths[index] + gapItems
        }
    }
}

private extension NSShadow {
    static var lensShadow: NSShadow {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.5)
        shadow.shadowBlurRadius = 10
        shadow.shadowOffset = CGSize(width: 0, height: -3)
        return shadow
    }
}
