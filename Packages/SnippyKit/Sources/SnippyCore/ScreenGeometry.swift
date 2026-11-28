// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics

/// Description of one physical display, independent of AppKit.
///
/// `frame` is in **Cocoa global coordinates**: points, origin at the bottom-left corner of the
/// primary display, y growing upwards. This is what `NSScreen.frame` reports.
public struct DisplayDescriptor: Sendable, Equatable, Hashable {
    public let id: UInt32
    public let frame: CGRect
    /// Backing scale factor (1 for non-Retina, 2 for Retina).
    public let scale: CGFloat

    public init(id: UInt32, frame: CGRect, scale: CGFloat) {
        self.id = id
        self.frame = frame
        self.scale = scale
    }

    /// Size of the display in pixels.
    public var pixelSize: (width: Int, height: Int) {
        ScreenGeometry.pixelSize(of: frame.size, scale: scale)
    }
}

/// Conversions between the coordinate spaces Snippy deals with.
///
/// * **Cocoa global** — points, origin bottom-left of the primary display (AppKit, `NSEvent.mouseLocation`).
/// * **Quartz global** — points, origin top-left of the primary display (CoreGraphics, ScreenCaptureKit,
///   `CGWindowListCopyWindowInfo`).
/// * **Image pixels** — origin top-left of a captured image, in pixels.
///
/// The primary display is the one whose Cocoa frame origin is `(0, 0)`.
public enum ScreenGeometry {

    /// Flips a rect between Cocoa and Quartz global space. The transform is its own inverse.
    public static func flip(_ rect: CGRect, primaryDisplayHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX,
               y: primaryDisplayHeight - rect.maxY,
               width: rect.width,
               height: rect.height)
    }

    /// Flips a point between Cocoa and Quartz global space. The transform is its own inverse.
    public static func flip(_ point: CGPoint, primaryDisplayHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryDisplayHeight - point.y)
    }

    /// The primary display's height, needed for flipping. Falls back to the first display.
    public static func primaryDisplayHeight(in displays: [DisplayDescriptor]) -> CGFloat {
        (displays.first { $0.frame.origin == .zero } ?? displays.first)?.frame.height ?? 0
    }

    /// The display containing a Cocoa global point. Display frames are treated as half-open on
    /// their max edges so a point on a shared border belongs to exactly one display. If the point
    /// lies outside every display (possible while the pointer is warping), the nearest display wins.
    public static func display(containing point: CGPoint, in displays: [DisplayDescriptor]) -> DisplayDescriptor? {
        if let hit = displays.first(where: { contains($0.frame, point) }) {
            return hit
        }
        return displays.min { distanceSquared(from: point, to: $0.frame) < distanceSquared(from: point, to: $1.frame) }
    }

    /// Converts a size in points to whole pixels for a given scale (rounded to the nearest pixel).
    public static func pixelSize(of size: CGSize, scale: CGFloat) -> (width: Int, height: Int) {
        (Int((size.width * scale).rounded()), Int((size.height * scale).rounded()))
    }

    /// Converts a rect given in Cocoa global points into a pixel rect inside an image captured from
    /// `display` (origin top-left). The result is snapped outward to whole pixels and clamped to
    /// the display's bounds. Returns `nil` if the rect doesn't intersect the display.
    public static func pixelRect(forGlobalRect rect: CGRect, on display: DisplayDescriptor) -> CGRect? {
        let clipped = rect.intersection(display.frame)
        guard !clipped.isNull, clipped.width > 0, clipped.height > 0 else { return nil }
        let localX = clipped.minX - display.frame.minX
        // Distance from the top edge of the display.
        let localY = display.frame.maxY - clipped.maxY
        let pixel = CGRect(x: localX * display.scale,
                           y: localY * display.scale,
                           width: clipped.width * display.scale,
                           height: clipped.height * display.scale)
        let bounds = CGRect(x: 0, y: 0,
                            width: CGFloat(display.pixelSize.width),
                            height: CGFloat(display.pixelSize.height))
        return snapOutward(pixel).intersection(bounds)
    }

    /// Expands a rect so that all its edges lie on whole numbers.
    public static func snapOutward(_ rect: CGRect) -> CGRect {
        // Tolerate floating-point noise such as 99.99999 so it doesn't grow by a whole pixel.
        let epsilon: CGFloat = 1e-6
        let minX = (rect.minX + epsilon).rounded(.down)
        let minY = (rect.minY + epsilon).rounded(.down)
        let maxX = (rect.maxX - epsilon).rounded(.up)
        let maxY = (rect.maxY - epsilon).rounded(.up)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    // MARK: - Private

    private static func contains(_ frame: CGRect, _ point: CGPoint) -> Bool {
        point.x >= frame.minX && point.x < frame.maxX && point.y >= frame.minY && point.y < frame.maxY
    }

    private static func distanceSquared(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return dx * dx + dy * dy
    }
}
