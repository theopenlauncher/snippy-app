// SPDX-License-Identifier: GPL-3.0-or-later
//
// Milestone 1 capture window: view, zoom, cut out, copy and save a capture. Milestone 3 replaces
// it with the full editor (selection, crop, annotations); see ROADMAP.md.

import AppKit
import SnippyCore
import SnippyDesign
import SwiftUI

final class CaptureWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, CaptureDocumentActions {

    var onClose: (() -> Void)?

    /// The capture as taken. Edits (cut-outs) live in `content`; exports use `exportCapture`.
    let capture: CapturedImage
    private unowned let environment: AppEnvironment
    private let scrollView = NSScrollView()
    private let canvas: CaptureCanvasView
    /// What the window shows: the image, or the two pieces of the last cut.
    private var content: CanvasContent
    /// `capture` with the edits applied: what Copy, Save and Drag export.
    private var exportCapture: CapturedImage
    /// A cut is being computed.
    private var isCutting = false
    private let readouts = ReadoutModel()
    private let dragExport: DragExport
    /// The Cut Out and Freeform Cut Out buttons; the active tool's icon is drawn in the accent color.
    private weak var cutRectangleItem: NSToolbarItem?
    private weak var cutFreeformItem: NSToolbarItem?

    private static let minMagnification: CGFloat = 0.05
    private static let maxMagnification: CGFloat = 32

    init(capture: CapturedImage, environment: AppEnvironment) {
        self.capture = capture
        self.environment = environment
        content = .image(capture.image)
        exportCapture = capture
        canvas = CaptureCanvasView(scale: capture.scale)
        dragExport = DragExport(capture: capture, preferences: environment.preferences)
        canvas.dragExport = dragExport
        canvas.show(content)

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: true)
        window.title = "Screenshot"
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 480, height: 320)
        window.collectionBehavior = [.fullScreenPrimary]
        window.tabbingMode = .disallowed
        super.init(window: window)
        window.delegate = self
        configureCanvas()
        configureScrollView()
        configureToolbar()
        updateReadouts()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: - Setup

    private func configureScrollView() {
        scrollView.contentView = CenteringClipView()
        scrollView.documentView = canvas
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.allowsMagnification = true
        scrollView.minMagnification = Self.minMagnification
        scrollView.maxMagnification = Self.maxMagnification
        // The checkerboard sits behind a transparent scroll view, so it fills the canvas around
        // the image and shows through transparent areas, at a constant size whatever the zoom.
        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false
        scrollView.automaticallyAdjustsContentInsets = true
        scrollView.setAccessibilityLabel("Screenshot")

        // Both are pinned to every edge of the window's content, so the checkerboard always
        // covers all of the visible canvas and grows with the window when it's resized.
        let canvas = NSView()
        let checkerboard = CheckerboardView()
        for view in [checkerboard, scrollView] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            canvas.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: canvas.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: canvas.trailingAnchor),
                view.topAnchor.constraint(equalTo: canvas.topAnchor),
                view.bottomAnchor.constraint(equalTo: canvas.bottomAnchor),
            ])
        }
        window?.contentView = canvas

        NotificationCenter.default.addObserver(self, selector: #selector(magnificationChanged),
                                               name: NSScrollView.didEndLiveMagnifyNotification, object: scrollView)
    }

    private func configureCanvas() {
        canvas.onDropped = { [weak self] in self?.dragDelivered() }
        canvas.onSelectionChanged = { [weak self] _ in self?.updateReadouts() }
        canvas.onApply = { [weak self] in self?.applyCut() }
        canvas.onExitTool = { [weak self] in self?.setTool(nil) }
        canvas.onHoverColor = { [weak self] color in
            // Over a transparent area the last color stays.
            if let color { self?.readouts.color = color }
        }
        canvas.onCopyColor = { [weak self] in self?.copyColor() }
        canvas.onGapChanged = { [weak self] gap in
            guard let self, case .split(let split, _) = content else { return }
            setContent(.split(split, gap: gap), actionName: "Move Pieces")
        }
    }

    private func configureToolbar() {
        let toolbar = NSToolbar(identifier: "SnippyCaptureToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window?.toolbar = toolbar
        window?.toolbarStyle = .unified
    }

    // MARK: - Presentation

    func present() {
        guard let window else { return }
        // Size the window to the image (up to 85 % of the screen the capture came from) and open
        // it on that screen (FEATURES A11).
        let screen = NSScreen.screens.first { $0.displayID == capture.displayID } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let toolbarAllowance: CGFloat = 60
        let maxContent = NSSize(width: visible.width * 0.85, height: visible.height * 0.85 - toolbarAllowance)
        let fit = min(1, maxContent.width / capture.pointSize.width, maxContent.height / capture.pointSize.height)
        let contentSize = NSSize(width: max(window.minSize.width, capture.pointSize.width * fit),
                                 height: max(window.minSize.height, capture.pointSize.height * fit + toolbarAllowance))
        window.setContentSize(contentSize)
        window.setFrameOrigin(NSPoint(x: visible.midX - window.frame.width / 2, y: visible.midY - window.frame.height / 2))
        environment.activationPolicy.present(window)
        window.makeFirstResponder(canvas)
        zoomToFit(nil)
    }

    /// Shows the window again as it was (e.g. un-minimizes it), without resizing it.
    func bringToFront() {
        guard let window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        environment.activationPolicy.present(window)
    }

    func windowWillClose(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self)
        window?.undoManager?.removeAllActions(withTarget: self)
        onClose?()
    }

    override func cancelOperation(_ sender: Any?) {
        close()
    }

    /// A drag-out landed in another app: like Copy and Save, the window has done its job.
    /// Closed on the next turn of the run loop, so the drag session finishes first.
    private func dragDelivered() {
        DispatchQueue.main.async { [weak self] in self?.close() }
    }

    // MARK: - CaptureDocumentActions

    @objc func copyImage(_ sender: Any?) {
        Task {
            if await environment.clipboard.copy(exportCapture) {
                environment.pulseStatusItem()
                environment.toasts.show(ToastContent(symbol: "doc.on.doc", title: "Screenshot copied"))
                close() // the capture is on the clipboard; the window has done its job
            }
        }
    }

    /// Copies the hex code of the color under the pointer (Tab). The window stays open, so
    /// more colors can be picked.
    private func copyColor() {
        guard let color = readouts.color else {
            NSSound.beep()
            return
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(color.hex, forType: .string)
        environment.toasts.show(ToastContent(symbol: "eyedropper", title: "Color copied", detail: color.hex))
    }

    /// ⌘C in the capture window copies the image.
    @objc func copy(_ sender: Any?) { copyImage(sender) }

    @objc func saveImage(_ sender: Any?) {
        Task {
            do {
                let url = try await environment.saveService.save(exportCapture)
                environment.pulseStatusItem()
                environment.toasts.show(ToastContent(symbol: "square.and.arrow.down", title: "Screenshot saved",
                                                     detail: SaveService.displayPath(url), actionTitle: "Show in Finder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
                close()
            } catch {
                presentSaveError(error)
            }
        }
    }

    @objc func saveImageAs(_ sender: Any?) {
        Task {
            do {
                if let url = try await environment.saveService.saveAs(exportCapture, from: window) {
                    environment.pulseStatusItem()
                    environment.toasts.show(ToastContent(symbol: "square.and.arrow.down", title: "Screenshot saved",
                                                         detail: SaveService.displayPath(url)))
                    close()
                }
            } catch {
                presentSaveError(error)
            }
        }
    }

    @objc func zoomIn(_ sender: Any?) { setMagnification(scrollView.magnification * 1.25) }
    @objc func zoomOut(_ sender: Any?) { setMagnification(scrollView.magnification / 1.25) }
    @objc func zoomToActualSize(_ sender: Any?) { setMagnification(1) }

    @objc func zoomToFit(_ sender: Any?) {
        scrollView.layoutSubtreeIfNeeded()
        // contentSize is the clip view's frame in window points, independent of magnification.
        let viewport = scrollView.contentSize
        let size = canvas.frame.size
        let fit = min(viewport.width / max(size.width, 1), viewport.height / max(size.height, 1))
        setMagnification(min(1, fit))
    }

    private func setMagnification(_ value: CGFloat) {
        let clamped = min(max(value, Self.minMagnification), Self.maxMagnification)
        let center = NSPoint(x: scrollView.contentView.bounds.midX, y: scrollView.contentView.bounds.midY)
        scrollView.setMagnification(clamped, centeredAt: center)
        magnificationChanged()
    }

    @objc private func magnificationChanged() {
        let magnification = scrollView.magnification
        readouts.zoom = "\(Int((magnification * 100).rounded()))%"
        canvas.updateRendering(magnification: magnification, backingScale: window?.backingScaleFactor ?? capture.scale)
    }

    /// Moving the window between a Retina and a non-Retina display changes how many screen
    /// pixels the image covers, so the preview is resampled for the new screen.
    func windowDidChangeBackingProperties(_ notification: Notification) {
        magnificationChanged()
    }

    // MARK: - Cut out

    @objc private func selectCutTool(_ sender: NSToolbarItem) {
        let requested: CutOutTool = sender.itemIdentifier == Item.cutFreeform ? .freeform : .rectangle
        // Clicking the active tool again puts it away.
        setTool(canvas.tool == requested ? nil : requested)
    }

    private func setTool(_ tool: CutOutTool?) {
        canvas.tool = tool
        // Plain buttons, not toolbar-selectable items: AppKit draws those as Settings-style tabs,
        // with a box around the selected one and no button border.
        cutRectangleItem?.image = Self.cutToolImage("rectangle.dashed", label: "Cut Out", active: tool == .rectangle)
        cutFreeformItem?.image = Self.cutToolImage("lasso", label: "Freeform Cut Out", active: tool == .freeform)
        if tool != nil { window?.makeFirstResponder(canvas) }
        updateReadouts()
    }

    /// Removes the selected band. The pieces of the previous cut are joined first, so each cut
    /// works on what is on screen.
    private func applyCut() {
        guard !isCutting, !canvas.selection.isEmpty else { return }
        let scale = capture.scale
        let polygon = canvas.selection.map { CGPoint(x: $0.x * scale, y: $0.y * scale) }
        let base = exportCapture.image
        isCutting = true
        Task {
            let split = await Task.detached(priority: .userInitiated) { CutOut.split(base, removing: polygon) }.value
            isCutting = false
            guard let split else {
                NSSound.beep() // nothing to remove, or nothing would be left
                return
            }
            if split.hasTwoPieces {
                setContent(.split(split, gap: 0), actionName: "Cut Out")
            } else if let joined = split.joined(gap: 0) {
                setContent(.image(joined), actionName: "Cut Out") // a cut at the top or bottom edge just trims
            }
            setTool(nil) // the new pieces can be dragged apart straight away
        }
    }

    /// Shows `new` and makes it undoable.
    private func setContent(_ new: CanvasContent, actionName: String) {
        let old = content
        content = new
        canvas.show(new)
        exportCapture = CapturedImage(image: new.flattened ?? capture.image, scale: capture.scale,
                                      sourceRect: capture.sourceRect, displayID: capture.displayID,
                                      kind: capture.kind, date: capture.date,
                                      frontmostAppName: capture.frontmostAppName)
        dragExport.capture = exportCapture
        updateReadouts()
        magnificationChanged()
        if let undoManager = window?.undoManager {
            undoManager.registerUndo(withTarget: self) { $0.setContent(old, actionName: actionName) }
            undoManager.setActionName(actionName)
        }
    }

    private func updateReadouts() {
        let pixels = content.pixelSize
        let points = CGSize(width: pixels.width / capture.scale, height: pixels.height / capture.scale)
        readouts.size = "\(Int(pixels.width))×\(Int(pixels.height)) px"
        readouts.sizeDetail = capture.scale > 1
            ? "\(Int(points.width.rounded()))×\(Int(points.height.rounded())) pt · @\(Int(capture.scale))x"
            : "Image size"
        readouts.hint = switch (canvas.tool, canvas.selection.isEmpty) {
        case (.some, false): "Return to cut out · Esc to clear"
        case (.rectangle, true): "Drag over the part to remove · ⇧ for a square"
        case (.freeform, true): "Draw around the part to remove"
        case (nil, _):
            if case .split = content { "Drag the pieces apart to add space · ⌘Z to undo" } else { "" }
        }
    }

    private func presentSaveError(_ error: Error) {
        guard let window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Couldn't save the screenshot"
        alert.informativeText = error.localizedDescription
        alert.beginSheetModal(for: window)
    }

    // MARK: - NSToolbarDelegate

    private enum Item {
        static let copy = NSToolbarItem.Identifier("copy")
        static let save = NSToolbarItem.Identifier("save")
        static let drag = NSToolbarItem.Identifier("drag")
        static let cutRectangle = NSToolbarItem.Identifier("cutRectangle")
        static let cutFreeform = NSToolbarItem.Identifier("cutFreeform")
        static let readouts = NSToolbarItem.Identifier("readouts")
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Item.copy, Item.save, Item.drag, .space, Item.cutRectangle, Item.cutFreeform, .flexibleSpace, Item.readouts]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch identifier {
        case Item.copy:
            return button(identifier, label: "Copy", symbol: "doc.on.doc", tooltip: "Copy image (⌘C)", action: #selector(copyImage(_:)))
        case Item.save:
            let item = NSMenuToolbarItem(itemIdentifier: identifier)
            item.label = "Save"
            item.image = NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: "Save")
            item.toolTip = "Save to your screenshots folder (⌘S). Click the arrow for Save As."
            item.target = self
            item.action = #selector(saveImage(_:))
            item.showsIndicator = true
            let menu = NSMenu()
            let saveAs = NSMenuItem(title: "Save As…", action: #selector(saveImageAs(_:)), keyEquivalent: "")
            saveAs.target = self
            menu.addItem(saveAs)
            item.menu = menu
            return item
        case Item.drag:
            let item = NSToolbarItem(itemIdentifier: identifier)
            let handle = DragHandleView(dragExport: dragExport, image: capture.image, pointSize: capture.pointSize)
            handle.onDropped = { [weak self] in self?.dragDelivered() }
            item.view = handle
            item.label = "Drag"
            item.toolTip = "Drag the screenshot into another app"
            return item
        case Item.cutRectangle:
            let item = button(identifier, label: "Cut Out", symbol: "rectangle.dashed",
                              tooltip: "Cut out: drag over a part to remove it and join what's above and below (⇧ for a square)",
                              action: #selector(selectCutTool(_:)))
            item.image = Self.cutToolImage("rectangle.dashed", label: "Cut Out", active: canvas.tool == .rectangle)
            cutRectangleItem = item
            return item
        case Item.cutFreeform:
            let item = button(identifier, label: "Freeform Cut Out", symbol: "lasso",
                              tooltip: "Freeform cut out: draw around a part to remove it and join what's above and below",
                              action: #selector(selectCutTool(_:)))
            item.image = Self.cutToolImage("lasso", label: "Freeform Cut Out", active: canvas.tool == .freeform)
            cutFreeformItem = item
            return item
        case Item.readouts:
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.view = NSHostingView(rootView: ReadoutsBar(model: readouts))
            item.label = "Info"
            return item
        default:
            return nil
        }
    }

    /// A cut-out tool's icon: in the accent color while the tool is active.
    private static func cutToolImage(_ symbol: String, label: String, active: Bool) -> NSImage? {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        guard active else { return image }
        return image?.withSymbolConfiguration(.init(paletteColors: [.controlAccentColor]))
    }

    private func button(_ id: NSToolbarItem.Identifier, label: String, symbol: String, tooltip: String, action: Selector) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.toolTip = tooltip
        item.target = self
        item.action = action
        item.isBordered = true
        return item
    }
}

// MARK: - Readouts

@Observable
private final class ReadoutModel {
    var size = ""
    var sizeDetail = ""
    var zoom = "100%"
    /// What the cut-out tool expects next, or empty.
    var hint = ""
    /// The color last under the pointer, or `nil` until the pointer has been over the image.
    var color: PixelColor?
}

private struct ReadoutsBar: View {
    let model: ReadoutModel

    var body: some View {
        HStack(spacing: SnippySpacing.l) {
            if !model.hint.isEmpty {
                Text(model.hint)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Divider().frame(height: 24)
            }
            if let color = model.color {
                ColorReadout(color: color)
                Divider().frame(height: 24)
            }
            ReadoutView(value: model.size, caption: model.sizeDetail)
            Divider().frame(height: 24)
            ReadoutView(value: model.zoom, caption: "Zoom")
        }
        .padding(.horizontal, SnippySpacing.s)
        .fixedSize()
    }
}

/// A swatch of the color under the pointer, its hex code and how to copy it.
private struct ColorReadout: View {
    let color: PixelColor

    var body: some View {
        HStack(spacing: SnippySpacing.s) {
            Circle()
                .fill(Color(.sRGB, red: Double(color.red) / 255, green: Double(color.green) / 255,
                            blue: Double(color.blue) / 255))
                .overlay(Circle().strokeBorder(.primary.opacity(0.2), lineWidth: 1))
                .frame(width: 18, height: 18)
            ReadoutView(value: color.hex, caption: "Tab to copy")
                .monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Color under pointer: \(color.hex). Press Tab to copy.")
    }
}

// MARK: - Canvas views

/// Draws a `CGImage` at its point size, as sharp as the current zoom allows:
///
/// * **Zoomed out** (more image pixels than screen pixels): shows a copy resampled with
///   high-quality Core Graphics interpolation at exactly the on-screen size, instead of letting
///   the GPU shrink the full image (which blurs or aliases text).
/// * **1:1**: the original pixels, untouched.
/// * **Zoomed in 2× or more**: nearest-neighbour, so individual pixels stay crisp squares.
final class PixelImageView: NSView, NSDraggingSource {

    /// When set, dragging the image drops it into other apps as a file.
    var dragExport: DragExport? {
        didSet { toolTip = dragExport == nil ? nil : "Drag to drop the image into another app" }
    }
    /// Called when a drag-out is dropped somewhere (not when it is cancelled).
    var onDropped: (() -> Void)?

    /// The full-resolution image this view shows.
    let image: CGImage
    private var mouseDownPoint: CGPoint?
    private var isDragging = false
    /// What the layer currently shows: `image` or a downsampled copy of it.
    private var displayedImage: CGImage
    /// Bumped on every zoom change so a slow resample can't replace a newer one.
    private var renderGeneration = 0

    init(image: CGImage, pointSize: CGSize) {
        self.image = image
        displayedImage = image
        super.init(frame: NSRect(origin: .zero, size: pointSize))
        wantsLayer = true
        layer?.contents = image
        layer?.contentsGravity = .resize
        layer?.magnificationFilter = .linear
        layer?.minificationFilter = .trilinear
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Captured screenshot, \(image.width) by \(image.height) pixels")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isOpaque: Bool { false }
    override var wantsUpdateLayer: Bool { true }

    // MARK: Drag-out

    override func resetCursorRects() {
        if dragExport != nil { addCursorRect(visibleRect, cursor: .openHand) }
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = event.locationInWindow
        isDragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isDragging, let start = mouseDownPoint, let dragExport else { return }
        let point = event.locationInWindow
        guard hypot(point.x - start.x, point.y - start.y) > 4 else { return }
        // A small preview under the pointer, whatever the zoom, rather than the full-size image.
        let size = ThumbnailController.thumbnailSize(for: frame.size)
        let local = convert(start, from: nil)
        let windowRect = CGRect(x: start.x - size.width / 2, y: start.y - size.height / 2,
                                width: size.width, height: size.height)
        var dragFrame = convert(windowRect, from: nil)
        dragFrame.origin = CGPoint(x: local.x - dragFrame.width / 2, y: local.y - dragFrame.height / 2)
        isDragging = dragExport.beginDrag(from: self, event: event, frame: dragFrame, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownPoint = nil
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy] : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        isDragging = false
        mouseDownPoint = nil
        if operation != [] { onDropped?() }
    }

    override func updateLayer() {
        layer?.contents = displayedImage
    }

    /// Picks the sharpest rendering for `magnification` on a screen with `backingScale`.
    func updateRendering(magnification: CGFloat, backingScale: CGFloat) {
        renderGeneration += 1
        let generation = renderGeneration
        // Screen pixels covered by one image pixel.
        let imageScale = CGFloat(image.width) / max(frame.width, 1)
        let screenPixelsPerImagePixel = magnification * backingScale / max(imageScale, 0.0001)

        layer?.magnificationFilter = screenPixelsPerImagePixel >= 2 ? .nearest : .linear

        // Within half a percent of 1:1 (or larger): the original pixels are the best we can do.
        guard screenPixelsPerImagePixel < 0.995 else {
            show(image)
            return
        }
        let targetWidth = Int((CGFloat(image.width) * screenPixelsPerImagePixel).rounded(.up))
        if displayedImage !== image, abs(displayedImage.width - targetWidth) <= 1 { return }
        Task { [weak self, image] in
            guard let scaled = await PreviewScaler.downsampled(image, toPixelWidth: targetWidth) else { return }
            guard let self, generation == self.renderGeneration else { return }
            self.show(scaled)
        }
    }

    private func show(_ newImage: CGImage) {
        guard newImage !== displayedImage else { return }
        displayedImage = newImage
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.contents = newImage
        CATransaction.commit()
    }
}

/// Keeps the document centred when it is smaller than the visible area.
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let documentView else { return rect }
        let frame = documentView.frame
        if rect.width > frame.width {
            rect.origin.x = (frame.width - rect.width) / 2
        }
        if rect.height > frame.height {
            rect.origin.y = (frame.height - rect.height) / 2
        }
        return rect
    }
}

/// A toolbar handle that drags the whole screenshot out as a file — handy when the image is
/// zoomed in and fills the window.
private final class DragHandleView: NSView, NSDraggingSource {

    /// Called when a drag-out is dropped somewhere (not when it is cancelled).
    var onDropped: (() -> Void)?

    private let dragExport: DragExport
    private let pointSize: CGSize
    private var mouseDownPoint: CGPoint?
    private var isDragging = false

    init(dragExport: DragExport, image: CGImage, pointSize: CGSize) {
        self.dragExport = dragExport
        self.pointSize = pointSize
        super.init(frame: NSRect(x: 0, y: 0, width: 36, height: 28))
        let icon = NSImageView(image: NSImage(systemSymbolName: "hand.draw",
                                              accessibilityDescription: "Drag screenshot")!)
        icon.symbolConfiguration = .init(pointSize: 14, weight: .regular)
        icon.contentTintColor = .secondaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 36),
            heightAnchor.constraint(equalToConstant: 28),
            icon.centerXAnchor.constraint(equalTo: centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        toolTip = "Drag the screenshot into another app"
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Drag screenshot")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        isDragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isDragging, let start = mouseDownPoint else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - start.x, point.y - start.y) > 3 else { return }
        let size = ThumbnailController.thumbnailSize(for: pointSize)
        let frame = CGRect(x: start.x - size.width / 2, y: start.y - size.height / 2,
                           width: size.width, height: size.height)
        isDragging = dragExport.beginDrag(from: self, event: event, frame: frame, source: self)
    }

    override func mouseUp(with event: NSEvent) { mouseDownPoint = nil }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy] : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        isDragging = false
        mouseDownPoint = nil
        if operation != [] { onDropped?() }
    }
}
