// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Observation
import SnippyCore
import SnippyDesign
import SwiftUI

/// What the scrolling-capture controls show.
@Observable
final class ScrollCaptureModel {

    enum Status: Equatable {
        case starting
        /// Automatic: Snippy is scrolling.
        case scrolling
        /// Manual: nothing has scrolled yet.
        case waitingForUser
        /// Manual: the user is scrolling and Snippy keeps up.
        case following
        /// Manual: a frame couldn't be lined up — usually scrolling too fast.
        case lostTrack
        case reachedLimit
        case finishing
    }

    let mode: ScrollCaptureSession.Mode
    /// Manual mode only because Accessibility is off: offer to allow it.
    let canEnableAutomatic: Bool
    var status: Status = .starting
    /// Size of the stitched image so far, in points.
    var pointSize: CGSize = .zero

    init(mode: ScrollCaptureSession.Mode, canEnableAutomatic: Bool) {
        self.mode = mode
        self.canEnableAutomatic = canEnableAutomatic
    }
}

/// The on-screen parts of a scrolling capture: an accent frame around the region and a small
/// control panel beside it. Both are non-activating (the app being captured stays frontmost) and
/// left out of the captured frames. The frame ignores the mouse so scrolling reaches the content.
final class ScrollCaptureHUD {

    private let region: CGRect
    private let display: DisplayDescriptor
    private let framePanel: NSPanel
    private let controlsPanel: NSPanel

    init(region: CGRect, display: DisplayDescriptor, model: ScrollCaptureModel,
         onDone: @escaping () -> Void, onCancel: @escaping () -> Void, onEnableAutomatic: @escaping () -> Void) {
        self.region = region
        self.display = display

        let outset = RegionFrameView.outset
        framePanel = Self.makePanel(frame: region.insetBy(dx: -outset, dy: -outset))
        framePanel.ignoresMouseEvents = true
        framePanel.contentView = RegionFrameView()
        framePanel.setAccessibilityElement(false)

        let hosting = NSHostingView(rootView: ScrollCaptureControls(model: model, onDone: onDone, onCancel: onCancel,
                                                                    onEnableAutomatic: onEnableAutomatic))
        let size = hosting.fittingSize
        hosting.frame = CGRect(origin: .zero, size: size)
        controlsPanel = Self.makePanel(frame: CGRect(origin: .zero, size: size))
        controlsPanel.contentView = hosting
        controlsPanel.hasShadow = true
        controlsPanel.setAccessibilityLabel("Scrolling capture controls")
        controlsPanel.setFrameOrigin(controlsOrigin(for: size))
    }

    func show() {
        framePanel.orderFrontRegardless()
        controlsPanel.orderFrontRegardless()
    }

    func close() {
        framePanel.orderOut(nil)
        controlsPanel.orderOut(nil)
    }

    /// Below the region if it fits on the display, else above, else inside along the bottom edge.
    private func controlsOrigin(for size: CGSize) -> CGPoint {
        let screen = NSScreen.screens.first { $0.displayID == display.id }
        let visible = screen?.visibleFrame ?? display.frame
        let gap = SnippySpacing.m
        let x = min(max(region.midX - size.width / 2, visible.minX + gap), visible.maxX - size.width - gap)
        if region.minY - gap - size.height >= visible.minY {
            return CGPoint(x: x, y: region.minY - gap - size.height)
        }
        if region.maxY + gap + size.height <= visible.maxY {
            return CGPoint(x: x, y: region.maxY + gap)
        }
        return CGPoint(x: x, y: max(region.minY, visible.minY) + gap)
    }

    private static func makePanel(frame: CGRect) -> NSPanel {
        let panel = ControlsPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        return panel
    }
}

/// Borderless panels can't become key by default, which makes their buttons ignore the first
/// click. Being non-activating, becoming key still doesn't activate Snippy.
private final class ControlsPanel: NSPanel {
    override var canBecomeKey: Bool { !ignoresMouseEvents }
    override var canBecomeMain: Bool { false }
}

/// An accent outline drawn just outside the captured region, so it never covers the content.
private final class RegionFrameView: NSView {
    static let outset: CGFloat = 4

    override func draw(_ dirtyRect: NSRect) {
        let line: CGFloat = 2
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: line / 2, dy: line / 2),
                                xRadius: Self.outset, yRadius: Self.outset)
        path.lineWidth = line
        SnippyColor.accentNS.setStroke()
        path.stroke()
    }
}

struct ScrollCaptureControls: View {
    let model: ScrollCaptureModel
    let onDone: () -> Void
    let onCancel: () -> Void
    let onEnableAutomatic: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: SnippySpacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: SnippySpacing.s) {
                Image(systemName: "arrow.up.and.down.text.horizontal")
                    .foregroundStyle(SnippyColor.accent)
                VStack(alignment: .leading, spacing: SnippySpacing.xxs) {
                    Text("Scrolling capture").font(SnippyFont.headline)
                    Text(message)
                        .font(SnippyFont.caption)
                        .foregroundStyle(model.status == .lostTrack ? SnippyColor.warning : SnippyColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: SnippySpacing.m)
                Text(sizeText)
                    .font(SnippyFont.readout)
                    .foregroundStyle(SnippyColor.textSecondary)
                    .contentTransition(.numericText())
            }
            HStack(spacing: SnippySpacing.s) {
                if model.canEnableAutomatic {
                    Button("Let Snippy Scroll…", action: onEnableAutomatic)
                        .buttonStyle(.link)
                        .font(SnippyFont.caption)
                        .help("Allow Accessibility so Snippy can scroll for you next time.")
                }
                Spacer()
                Button("Cancel", action: onCancel)
                Button("Done", action: onDone)
                    .buttonStyle(.borderedProminent)
                    .disabled(model.status == .finishing)
            }
            .controlSize(.small)
        }
        .padding(SnippySpacing.m)
        .frame(width: 340)
        .background(HUDMaterial())
        .clipShape(RoundedRectangle(cornerRadius: SnippyRadius.hud, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private var message: String {
        switch model.status {
        case .starting: "Getting ready…"
        case .scrolling: "Scrolling… Press Return or Esc to stop."
        case .waitingForUser: "Scroll down slowly. Press Return or Esc when you're done."
        case .following: "Keep scrolling. Press Return or Esc when you're done."
        case .lostTrack: "Too fast — scroll back up a little, then continue more slowly."
        case .reachedLimit: "Reached the maximum length."
        case .finishing: "Finishing…"
        }
    }

    private var sizeText: String {
        let width = Int(model.pointSize.width.rounded()), height = Int(model.pointSize.height.rounded())
        return "\(width) × \(height)"
    }
}

extension ScrollCaptureControls {
    /// A mid-capture state, for `--render-snapshots`.
    static func preview() -> ScrollCaptureControls {
        let model = ScrollCaptureModel(mode: .manual, canEnableAutomatic: true)
        model.status = .following
        model.pointSize = CGSize(width: 820, height: 4_360)
        return ScrollCaptureControls(model: model, onDone: {}, onCancel: {}, onEnableAutomatic: {})
    }
}
