// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SnippyCore
import SnippyDesign

/// A floating preview shown after an area capture instead of the full window (FEATURES B2).
///
/// Hover for Copy, Save, Open and Close; click to open; drag it into any app to drop the image
/// file. It hides itself after the delay chosen in Settings → Capture (hovering pauses the timer).
final class ThumbnailController {

    private unowned let environment: AppEnvironment
    private var panel: NSPanel?
    private var capture: CapturedImage?
    private var hideWork: DispatchWorkItem?

    init(environment: AppEnvironment) {
        self.environment = environment
    }

    func show(_ capture: CapturedImage) {
        dismiss(animated: false)
        self.capture = capture

        let size = Self.thumbnailSize(for: capture.pointSize)
        let view = ThumbnailView(frame: CGRect(origin: .zero, size: size), image: capture.image)
        view.onCopy = { [weak self] in self?.copy() }
        view.onSave = { [weak self] in self?.save() }
        view.onOpen = { [weak self] in self?.open() }
        view.onClose = { [weak self] in self?.dismiss(animated: true) }
        view.onHover = { [weak self] hovering in hovering ? self?.cancelTimer() : self?.scheduleHide() }
        view.dragFile = { [weak self] in self?.writeDragFile() }
        view.onDragEnded = { [weak self] dropped in if dropped { self?.dismiss(animated: true) } }

        let panel = NSPanel(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = false
        panel.contentView = view
        panel.setAccessibilityLabel("Screenshot thumbnail")

        let screen = NSScreen.screens.first { $0.displayID == capture.displayID } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        let origin = CGPoint(x: visible.maxX - size.width - SnippySpacing.l, y: visible.minY + SnippySpacing.l)
        let reduceMotion = SnippyMotion.reduceMotion
        panel.setFrameOrigin(reduceMotion ? origin : CGPoint(x: origin.x + 40, y: origin.y))
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        self.panel = panel
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.1 : 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrameOrigin(origin)
        }
        scheduleHide()
    }

    func dismiss(animated: Bool) {
        cancelTimer()
        guard let panel else { return }
        self.panel = nil
        capture = nil
        guard animated else { panel.orderOut(nil); return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.18
            panel.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated { panel.orderOut(nil) }
        })
    }

    // MARK: - Actions

    private func copy() {
        guard let capture else { return }
        Task {
            if await environment.clipboard.copy(capture) {
                environment.toasts.show(ToastContent(symbol: "doc.on.doc", title: "Screenshot copied"))
                environment.pulseStatusItem()
            }
            dismiss(animated: true)
        }
    }

    private func save() {
        guard let capture else { return }
        Task {
            do {
                let url = try await environment.saveService.save(capture)
                environment.toasts.show(ToastContent(symbol: "square.and.arrow.down", title: "Screenshot saved",
                                                     detail: SaveService.displayPath(url), actionTitle: "Show in Finder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
                dismiss(animated: true)
            } catch {
                environment.captureCoordinator.presentError(error)
            }
        }
    }

    private func open() {
        guard let capture else { return }
        dismiss(animated: true)
        environment.openViewer(for: capture)
    }

    /// Encodes the capture into a temporary file for drag-out, named like a saved screenshot.
    private func writeDragFile() -> URL? {
        guard let capture else { return nil }
        let preferences = environment.preferences
        let options = preferences.exportOptions
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Snippy Drag", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = preferences.filenameTemplate.render(date: capture.date, appName: capture.frontmostAppName)
        let url = folder.appendingPathComponent(name).appendingPathExtension(options.format.fileExtension)
        guard let data = try? ExportRenderer.encode(capture, options: options),
              (try? data.write(to: url, options: .atomic)) != nil else { return nil }
        return url
    }

    // MARK: - Timer

    private func scheduleHide() {
        cancelTimer()
        let seconds = environment.preferences.thumbnailAutoHideSeconds
        guard seconds > 0 else { return }
        let work = DispatchWorkItem { [weak self] in self?.dismiss(animated: true) }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds), execute: work)
    }

    private func cancelTimer() {
        hideWork?.cancel()
        hideWork = nil
    }

    static func thumbnailSize(for pointSize: CGSize) -> CGSize {
        let maxSize = CGSize(width: 240, height: 170)
        let minSide: CGFloat = 96
        guard pointSize.width > 0, pointSize.height > 0 else { return maxSize }
        let factor = min(maxSize.width / pointSize.width, maxSize.height / pointSize.height, 1)
        return CGSize(width: max(pointSize.width * factor, minSide).rounded(),
                      height: max(pointSize.height * factor, minSide * 0.6).rounded())
    }
}

/// The thumbnail itself: the image, hover controls, click-to-open and drag-out.
private final class ThumbnailView: NSView, NSDraggingSource {

    var onCopy: (() -> Void)?
    var onSave: (() -> Void)?
    var onOpen: (() -> Void)?
    var onClose: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    var dragFile: (() -> URL?)?
    var onDragEnded: ((Bool) -> Void)?

    private let image: CGImage
    private let imageView = PassthroughView()
    private let controls = NSStackView()
    private let closeButton: NSButton
    private var mouseDownPoint: CGPoint?
    private var isDragging = false

    init(frame: CGRect, image: CGImage) {
        self.image = image
        closeButton = NSButton()
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = SnippyRadius.panel
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
        layer?.borderWidth = 1

        let checkerboard = CheckerboardView(frame: bounds)
        checkerboard.tileSize = 6
        checkerboard.autoresizingMask = [.width, .height]
        addSubview(checkerboard)

        imageView.frame = bounds
        imageView.autoresizingMask = [.width, .height]
        imageView.wantsLayer = true
        imageView.layer?.contents = image
        imageView.layer?.contentsGravity = .resizeAspect
        imageView.layer?.minificationFilter = .trilinear
        addSubview(imageView)

        controls.orientation = .horizontal
        controls.spacing = SnippySpacing.xs
        controls.edgeInsets = NSEdgeInsets(top: 4, left: 6, bottom: 4, right: 6)
        controls.wantsLayer = true
        controls.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.6).cgColor
        controls.layer?.cornerRadius = SnippyRadius.control
        for (symbol, label, action) in [("doc.on.doc", "Copy", #selector(copyClicked)),
                                        ("square.and.arrow.down", "Save", #selector(saveClicked)),
                                        ("arrow.up.left.and.arrow.down.right", "Open", #selector(openClicked))] {
            controls.addArrangedSubview(makeButton(symbol: symbol, label: label, action: action))
        }
        controls.translatesAutoresizingMaskIntoConstraints = false
        addSubview(controls)

        configure(closeButton, symbol: "xmark", label: "Close", action: #selector(closeClicked))
        closeButton.wantsLayer = true
        closeButton.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.6).cgColor
        closeButton.layer?.cornerRadius = 11
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(closeButton)

        NSLayoutConstraint.activate([
            controls.centerXAnchor.constraint(equalTo: centerXAnchor),
            controls.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -SnippySpacing.s),
            closeButton.topAnchor.constraint(equalTo: topAnchor, constant: SnippySpacing.xs),
            closeButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SnippySpacing.xs),
            closeButton.widthAnchor.constraint(equalToConstant: 22),
            closeButton.heightAnchor.constraint(equalToConstant: 22),
        ])
        setControlsVisible(false)
        toolTip = "Click to open · Drag to drop the image into another app"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Swaps the full-size image for one resampled to the thumbnail's exact on-screen pixels, so
    /// it looks sharp rather than jagged. Redone if the panel moves to a screen of another scale.
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refreshPreview()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshPreview()
    }

    private func refreshPreview() {
        guard let window else { return }
        let backingScale = window.backingScaleFactor
        let fit = min(bounds.width / CGFloat(image.width), bounds.height / CGFloat(image.height))
        let targetWidth = Int((CGFloat(image.width) * fit * backingScale).rounded(.up))
        Task { [weak self, image] in
            let scaled = await PreviewScaler.downsampled(image, toPixelWidth: targetWidth) ?? image
            guard let self, self.window?.backingScaleFactor == backingScale else { return }
            self.imageView.layer?.contents = scaled
        }
    }

    private func makeButton(symbol: String, label: String, action: Selector) -> NSButton {
        let button = NSButton()
        configure(button, symbol: symbol, label: label, action: action)
        button.widthAnchor.constraint(equalToConstant: 26).isActive = true
        button.heightAnchor.constraint(equalToConstant: 22).isActive = true
        return button
    }

    private func configure(_ button: NSButton, symbol: String, label: String, action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
        button.isBordered = false
        button.contentTintColor = .white
        button.target = self
        button.action = action
        button.toolTip = label
        button.setAccessibilityLabel(label)
    }

    private func setControlsVisible(_ visible: Bool) {
        controls.isHidden = !visible
        closeButton.isHidden = !visible
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) { setControlsVisible(true); onHover?(true) }
    override func mouseExited(with event: NSEvent) { setControlsVisible(false); onHover?(false) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @objc private func copyClicked() { onCopy?() }
    @objc private func saveClicked() { onSave?() }
    @objc private func openClicked() { onOpen?() }
    @objc private func closeClicked() { onClose?() }

    // MARK: Click & drag

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        isDragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isDragging, let start = mouseDownPoint else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - start.x, point.y - start.y) > 4, let url = dragFile?() else { return }
        isDragging = true
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let preview = NSImage(cgImage: image, size: bounds.size)
        item.setDraggingFrame(bounds, contents: preview)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        defer { mouseDownPoint = nil }
        if !isDragging, mouseDownPoint != nil { onOpen?() }
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy] : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        isDragging = false
        onDragEnded?(operation != [])
    }
}

/// A display-only view that lets clicks and drags fall through to the view underneath.
private final class PassthroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
