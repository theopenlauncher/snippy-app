// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics

/// A window that can be picked or snapped to in the capture overlay.
///
/// `frame` is in **Cocoa global coordinates** (points, origin bottom-left of the primary display).
public struct WindowInfo: Sendable, Equatable, Hashable {
    public let id: UInt32
    public let frame: CGRect
    public let ownerPID: Int32
    public let ownerName: String
    public let title: String

    public init(id: UInt32, frame: CGRect, ownerPID: Int32, ownerName: String = "", title: String = "") {
        self.id = id
        self.frame = frame
        self.ownerPID = ownerPID
        self.ownerName = ownerName
        self.title = title
    }

    /// "App — Title", or whichever of the two is known.
    public var displayName: String {
        switch (ownerName.isEmpty, title.isEmpty) {
        case (false, false): "\(ownerName) — \(title)"
        case (false, true): ownerName
        case (true, false): title
        case (true, true): "Window"
        }
    }
}

/// The selection being dragged out in the overlay. Points are Cocoa global points.
public struct AreaSelection: Sendable, Equatable {
    /// Where the drag started; `nil` until the mouse goes down.
    public var anchor: CGPoint?
    /// The moving corner (follows the pointer).
    public var current: CGPoint
    /// Shift held: keep the selection square.
    public var constrainSquare: Bool

    public init(anchor: CGPoint? = nil, current: CGPoint = .zero, constrainSquare: Bool = false) {
        self.anchor = anchor
        self.current = current
        self.constrainSquare = constrainSquare
    }

    public var isDragging: Bool { anchor != nil }

    /// The selected rectangle, or `nil` before a drag starts.
    public var rect: CGRect? {
        anchor.map { SelectionMath.rect(from: $0, to: current, square: constrainSquare) }
    }
}

/// Pure maths behind the area selector. No AppKit, so it's unit-tested.
public enum SelectionMath {

    /// Minimum size (in points) for a drag to count as a selection rather than a click.
    public static let minimumSelectionSize: CGFloat = 2

    /// Distance (in points) within which a selection edge snaps to a window edge.
    public static let defaultSnapThreshold: CGFloat = 8

    /// Pointer speed while ⌘ is held.
    public static let precisionFactor: CGFloat = 0.25

    /// The rectangle spanned by two corners. With `square`, the side is the larger of the two
    /// distances and the rectangle grows from `anchor` towards `point`, in whichever quadrant the
    /// pointer is.
    public static func rect(from anchor: CGPoint, to point: CGPoint, square: Bool) -> CGRect {
        var dx = point.x - anchor.x
        var dy = point.y - anchor.y
        if square {
            let side = max(abs(dx), abs(dy))
            dx = dx < 0 ? -side : side
            dy = dy < 0 ? -side : side
        }
        return CGRect(x: min(anchor.x, anchor.x + dx),
                      y: min(anchor.y, anchor.y + dy),
                      width: abs(dx),
                      height: abs(dy))
    }

    /// Whether a rect is big enough to capture (otherwise the drag was really a click).
    public static func isUsable(_ rect: CGRect?) -> Bool {
        guard let rect else { return false }
        return rect.width >= minimumSelectionSize && rect.height >= minimumSelectionSize
    }

    /// Rounds a point to the pixel grid of a display with the given scale, so selection edges never
    /// fall between physical pixels.
    public static func snapToPixelGrid(_ point: CGPoint, scale: CGFloat) -> CGPoint {
        let scale = max(scale, 1)
        return CGPoint(x: (point.x * scale).rounded() / scale,
                       y: (point.y * scale).rounded() / scale)
    }

    /// Moves a point by whole physical pixels (`dx`, `dy` in pixels; `+dy` is *up* in Cocoa space).
    public static func nudge(_ point: CGPoint, dx: Int, dy: Int, scale: CGFloat) -> CGPoint {
        let scale = max(scale, 1)
        let snapped = snapToPixelGrid(point, scale: scale)
        return CGPoint(x: snapped.x + CGFloat(dx) / scale, y: snapped.y + CGFloat(dy) / scale)
    }

    /// Keeps a point inside the given displays. Max edges are inclusive here, because a selection
    /// corner may legitimately sit on the far edge of a display.
    public static func clamp(_ point: CGPoint, to displays: [DisplayDescriptor]) -> CGPoint {
        if displays.contains(where: { closedContains($0.frame, point) }) { return point }
        guard let display = ScreenGeometry.display(containing: point, in: displays) else { return point }
        let frame = display.frame
        return CGPoint(x: min(max(point.x, frame.minX), frame.maxX),
                       y: min(max(point.y, frame.minY), frame.maxY))
    }

    /// Precision pointer: the point moves by only a fraction of the mouse movement.
    /// `delta` uses Cocoa orientation (+y is up).
    public static func precisionMove(_ point: CGPoint, delta: CGVector, factor: CGFloat = precisionFactor) -> CGPoint {
        CGPoint(x: point.x + delta.dx * factor, y: point.y + delta.dy * factor)
    }

    /// Snaps each coordinate of `point` independently to the nearest window edge within
    /// `threshold`. An edge only counts when the point is level with it (within the threshold), so
    /// a selection snaps to the window it's actually next to, not to a distant one in line with it.
    public static func snap(_ point: CGPoint, toEdgesOf windows: [CGRect],
                            threshold: CGFloat = defaultSnapThreshold) -> CGPoint {
        var bestX: (distance: CGFloat, value: CGFloat)?
        var bestY: (distance: CGFloat, value: CGFloat)?
        for frame in windows {
            let levelVertically = point.y >= frame.minY - threshold && point.y <= frame.maxY + threshold
            let levelHorizontally = point.x >= frame.minX - threshold && point.x <= frame.maxX + threshold
            if levelVertically {
                for edge in [frame.minX, frame.maxX] {
                    let distance = abs(point.x - edge)
                    if distance <= threshold, distance < (bestX?.distance ?? .infinity) { bestX = (distance, edge) }
                }
            }
            if levelHorizontally {
                for edge in [frame.minY, frame.maxY] {
                    let distance = abs(point.y - edge)
                    if distance <= threshold, distance < (bestY?.distance ?? .infinity) { bestY = (distance, edge) }
                }
            }
        }
        return CGPoint(x: bestX?.value ?? point.x, y: bestY?.value ?? point.y)
    }

    /// The front-most window containing `point`. `windows` must be ordered front to back, as
    /// `CGWindowListCopyWindowInfo` returns them.
    public static func window(at point: CGPoint, in windows: [WindowInfo]) -> WindowInfo? {
        windows.first { closedContains($0.frame, point) }
    }

    private static func closedContains(_ frame: CGRect, _ point: CGPoint) -> Bool {
        point.x >= frame.minX && point.x <= frame.maxX && point.y >= frame.minY && point.y <= frame.maxY
    }
}

/// Stores the last area as text so *Repeat last area* survives relaunches.
public enum RectCodec {
    public static func encode(_ rect: CGRect) -> String {
        [rect.minX, rect.minY, rect.width, rect.height].map { String(Double($0)) }.joined(separator: ",")
    }

    public static func decode(_ string: String?) -> CGRect? {
        guard let string else { return nil }
        let values = string.split(separator: ",").compactMap { Double($0) }
        guard values.count == 4, values[2] > 0, values[3] > 0, values.allSatisfy(\.isFinite) else { return nil }
        return CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
    }
}
