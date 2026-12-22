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
    /// The screenshot is being uploaded to Google Lens.
    private var isSearching = false
    private let readouts = ReadoutModel()
    /// The toolbar's readouts bar, and the monitor that puts its hidden readouts away again.
    private weak var readoutsView: NSView?
    private var overflowMonitor: Any?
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
        canvas.show(content)

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: true)
        window.title = "Screenshot"
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 540, height: 320)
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
        setOverflowPage(0)
        NotificationCenter.default.removeObserver(self)
        window?.undoManager?.removeAllActions(withTarget: self)
        onClose?()
    }

    override func cancelOperation(_ sender: Any?) {
        if readouts.overflowPage > 0 {
            setOverflowPage(0) // Esc first puts the hidden readouts away
        } else {
            close()
        }
    }

    func windowDidResignKey(_ notification: Notification) { setOverflowPage(0) }
    func windowDidResize(_ notification: Notification) { setOverflowPage(0) }

    // MARK: - Readouts overflow

    /// Shows a page of the readouts bar: 0 is the readouts that fit, and the chevron steps
    /// through pages of the ones that don't. While another page shows, a click anywhere outside
    /// the bar goes back to the first.
    private func setOverflowPage(_ page: Int) {
        guard readouts.overflowPage != page else { return }
        withAnimation(.easeInOut(duration: Self.readoutsAnimation)) { readouts.overflowPage = page }
        if page == 0, let overflowMonitor {
            NSEvent.removeMonitor(overflowMonitor)
            self.overflowMonitor = nil
        }
        guard page > 0, overflowMonitor == nil else { return }
        overflowMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self, let bar = readoutsView else { return event }
            let insideBar = event.window === bar.window && bar.bounds.contains(bar.convert(event.locationInWindow, from: nil))
            if !insideBar { setOverflowPage(0) } // the chevron in the bar handles its own clicks
            return event
        }
    }

    private static let readoutsAnimation: TimeInterval = 0.25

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

    /// Searches the screenshot (with any cut-outs) with Google Lens, in a window of its own. This
    /// window stays open, so the screenshot can still be copied or saved.
    @objc func searchWithGoogleLens(_ sender: Any?) {
        guard !isSearching else { return }
        isSearching = true
        Task {
            defer { isSearching = false }
            do {
                try await LensSearchService.search(exportCapture, activationPolicy: environment.activationPolicy)
            } catch {
                presentSearchError(error)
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

    private func presentSearchError(_ error: Error) {
        guard let window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Couldn't search with Google Lens"
        alert.informativeText = error.localizedDescription
        alert.beginSheetModal(for: window)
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
        static let search = NSToolbarItem.Identifier("searchLens")
        static let cutRectangle = NSToolbarItem.Identifier("cutRectangle")
        static let cutFreeform = NSToolbarItem.Identifier("cutFreeform")
        static let readouts = NSToolbarItem.Identifier("readouts")
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Item.copy, Item.save, Item.drag, Item.search, .space, Item.cutRectangle, Item.cutFreeform, .space, Item.readouts]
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
        case Item.search:
            return button(identifier, label: "Search", symbol: "magnifyingglass",
                          tooltip: "Search with Google Lens",
                          action: #selector(searchWithGoogleLens(_:)))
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
            let bar = ReadoutsBar(model: readouts) { [weak self] page in self?.setOverflowPage(page) }
            let hosting = NSHostingView(rootView: bar)
            // The bar fills the free space of the toolbar, so it knows how much room it has, and
            // draws its own glass around just the readouts it shows; the toolbar's glass would
            // cover all of the room (see `isBordered` below).
            hosting.sizingOptions = [.minSize]
            hosting.widthAnchor.constraint(lessThanOrEqualToConstant: 4000).isActive = true
            item.view = hosting
            readoutsView = hosting
            item.label = "Info"
            item.visibilityPriority = .user
            item.isBordered = false // no toolbar glass: the bar draws its own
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
    /// The page of readouts the bar shows: 0 for the ones that fit, then pages of the rest.
    var overflowPage = 0
}

/// One readout in the toolbar's readouts bar, in the order they appear.
private enum Readout: CaseIterable, Hashable {
    case hint, color, size, zoom

    /// Which readouts stay visible first when the bar is short of room.
    static let priority: [Readout] = [.color, .size, .zoom, .hint]
}

/// The readouts on the right of the toolbar. When the window is too narrow for all of them, the
/// ones that fit stay (the color first, then the image size, the zoom and the hint), and a small
/// chevron steps through pages of the rest, then back.
private struct ReadoutsBar: View {
    let model: ReadoutModel
    /// The chevron was clicked: show this page.
    let onSelectPage: (Int) -> Void

    /// Each readout's natural width, measured off-screen.
    @State private var widths: [Readout: CGFloat] = [:]
    /// The width the toolbar gives the bar.
    @State private var room: CGFloat = 0
    @State private var chevronHovered = false

    private static let dividerGap = SnippySpacing.l * 2 + 1
    private static let chevronWidth: CGFloat = 22

    var body: some View {
        let present = Readout.allCases.filter(isPresent)
        let pages = pages(present, in: room - Self.glassPadding * 2)
        let page = min(model.overflowPage, pages.count - 1)
        let shown = pages[page]
        // The hint is the one readout that is shortened, if it still doesn't fit.
        let hintRoom = room - Self.glassPadding * 2 - SnippySpacing.s - Self.chevronWidth
            - totalWidth(shown.filter { $0 != .hint }) - (shown.count > 1 ? Self.dividerGap : 0)

        let compact = totalWidth(Array(Readout.priority.filter(present.contains).prefix(1)))
            + (present.count > 1 ? Self.chevronWidth + SnippySpacing.s : 0) + Self.glassPadding * 2

        HStack(spacing: SnippySpacing.s) {
            // Pages cross-fade in place while the glass resizes around them.
            ZStack(alignment: .trailing) {
                HStack(spacing: SnippySpacing.l) {
                    ForEach(Array(shown.enumerated()), id: \.element) { index, readout in
                        if index > 0 { Divider().frame(height: 24) }
                        view(for: readout, hintWidth: room > 0 ? max(60, hintRoom) : nil)
                    }
                }
                .id(page)
                .transition(.opacity)
            }
            .frame(width: shownWidth(shown, hintRoom: hintRoom), alignment: .trailing)
            if pages.count > 1 { chevron(page: page, of: pages.count) }
        }
        .fixedSize()
        .padding(.horizontal, Self.glassPadding)
        .frame(height: 36)
        .clipShape(Capsule()) // what's leaving stays inside the glass
        .modifier(ReadoutsGlass())
        .background(measurements(present))
        .onPreferenceChange(ReadoutWidthsKey.self) { widths = $0 }
        // Fills the free space so the bar knows its room; the readouts and their glass sit at the
        // trailing end and resize with an animation when they change.
        .frame(minWidth: compact, maxWidth: .infinity, alignment: .trailing)
        .background(GeometryReader { proxy in
            Color.clear.preference(key: RoomKey.self, value: proxy.size.width)
        })
        .onPreferenceChange(RoomKey.self) { room = $0 }
    }

    /// Space between the glass's edge and the readouts.
    private static let glassPadding: CGFloat = 12

    /// Steps to the next page; on the last one it points back and returns to the first.
    private func chevron(page: Int, of count: Int) -> some View {
        let isLast = page == count - 1
        return Button { onSelectPage(isLast ? 0 : page + 1) } label: {
            Image(systemName: isLast ? "chevron.right" : "chevron.left")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(page > 0 ? Color.accentColor : .secondary)
                .frame(width: Self.chevronWidth, height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(.primary.opacity(chevronHovered ? 0.08 : 0)))
                .contentShape(Rectangle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .onHover { chevronHovered = $0 }
        .help(isLast ? "Back to the main readouts" : "Show more info")
        .accessibilityLabel(isLast ? "Show main readouts" : "Show more info")
    }

    private func isPresent(_ readout: Readout) -> Bool {
        switch readout {
        case .hint: !model.hint.isEmpty
        case .color: model.color != nil
        case .size, .zoom: true
        }
    }

    @ViewBuilder
    private func view(for readout: Readout, hintWidth: CGFloat? = nil) -> some View {
        switch readout {
        case .hint:
            let text = Text(model.hint)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            if let hintWidth, let natural = widths[.hint], natural > hintWidth {
                text.frame(width: hintWidth, alignment: .leading)
            } else {
                text
            }
        case .color:
            if let color = model.color { ColorReadout(color: color).fixedSize() }
        case .size:
            ReadoutView(value: model.size, caption: model.sizeDetail).fixedSize()
        case .zoom:
            ReadoutView(value: model.zoom, caption: "Zoom").fixedSize()
        }
    }

    /// Every present readout at its natural size, invisible, to learn its width.
    private func measurements(_ present: [Readout]) -> some View {
        ZStack {
            ForEach(present, id: \.self) { readout in
                view(for: readout)
                    .fixedSize()
                    .hidden()
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: ReadoutWidthsKey.self, value: [readout: proxy.size.width])
                    })
            }
        }
    }

    /// The width of the readouts on show, so the glass can animate to it; `nil` until measured.
    private func shownWidth(_ shown: [Readout], hintRoom: CGFloat) -> CGFloat? {
        guard shown.allSatisfy({ widths[$0] != nil }) else { return nil }
        var width = totalWidth(shown)
        if shown.contains(.hint), room > 0, let natural = widths[.hint] {
            width -= natural - min(natural, max(60, hintRoom))
        }
        return width
    }

    private func totalWidth(_ readouts: [Readout]) -> CGFloat {
        guard !readouts.isEmpty else { return 0 }
        return readouts.reduce(0) { $0 + (widths[$1] ?? 0) } + CGFloat(readouts.count - 1) * Self.dividerGap
    }

    /// The readouts split into pages that each fit in `width`, in display order. The first page
    /// has the readouts that matter most (the color, then the image size, the zoom and the hint).
    private func pages(_ present: [Readout], in width: CGFloat) -> [[Readout]] {
        // Until the bar has been measured and laid out, or when everything fits: one page.
        guard width > 0, widths.count >= present.count, totalWidth(present) > width + 0.5 else { return [present] }
        let room = width - Self.chevronWidth - SnippySpacing.s
        var first: Set<Readout> = []
        for readout in Readout.priority where present.contains(readout) {
            let candidate = present.filter { first.contains($0) || $0 == readout }
            if first.isEmpty || totalWidth(candidate) <= room { first.insert(readout) }
        }
        var pages = [present.filter(first.contains)]
        var page: [Readout] = []
        for readout in present where !first.contains(readout) {
            if !page.isEmpty, totalWidth(page + [readout]) > room {
                pages.append(page)
                page = []
            }
            page.append(readout) // alone on a page, the hint is shortened to fit
        }
        if !page.isEmpty { pages.append(page) }
        return pages
    }
}

private struct RoomKey: SwiftUI.PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// The glass the toolbar draws around its other items (macOS 26 and later), around the readouts,
/// which stay in front of it. Earlier versions draw no background behind toolbar items, so neither
/// does the bar.
private struct ReadoutsGlass: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: Capsule())
        } else {
            content
        }
    }
}

private struct ReadoutWidthsKey: SwiftUI.PreferenceKey {
    static let defaultValue: [Readout: CGFloat] = [:]
    static func reduce(value: inout [Readout: CGFloat], nextValue: () -> [Readout: CGFloat]) {
        value.merge(nextValue()) { $1 }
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
final class PixelImageView: NSView {

    /// The full-resolution image this view shows.
    let image: CGImage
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
