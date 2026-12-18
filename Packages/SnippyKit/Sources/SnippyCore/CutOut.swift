// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import Foundation

/// "Cut out": removes a band from the middle of an image and joins what is above it to what is
/// below it.
///
/// The user selects a shape (a rectangle or a freeform lasso). Column by column, everything from
/// the shape's top edge to its bottom edge is removed; columns the shape doesn't reach use the
/// nearest edge it does reach, so the removed band always spans the full width. The image splits
/// into a **top piece** (above the band) and a **bottom piece** (below it). The bottom piece then
/// moves up as far as it can without overlapping the top piece; where the band's edges are curved,
/// the space left between the pieces is transparent. The pieces can be pulled further apart with
/// a `gap`.
///
/// All coordinates are top-left-origin, y down.
public enum CutOut {

    /// The removed band, per column: column `x` loses `upper[x] ..< lower[x]`.
    public struct Band: Equatable, Sendable {
        public let upper: [Int]
        public let lower: [Int]

        public var columns: Int { upper.count }
    }

    /// The band `polygon` removes from an image `columns` wide and `height` tall, sampled at each
    /// column's centre. `nil` if the polygon spans no column or removes nothing.
    ///
    /// The units are up to the caller: pixels for the real cut, points for an on-screen preview.
    public static func band(removing polygon: [CGPoint], columns: Int, height: Int) -> Band? {
        guard columns > 0, height > 0, polygon.count >= 2 else { return nil }
        var top = [CGFloat?](repeating: nil, count: columns)
        var bottom = [CGFloat?](repeating: nil, count: columns)

        // Each edge (including the closing one) contributes its crossings to the columns it spans.
        for index in polygon.indices {
            let a = polygon[index]
            let b = polygon[(index + 1) % polygon.count]
            guard a.x != b.x else { continue }
            let (left, right) = a.x < b.x ? (a, b) : (b, a)
            // Columns whose centre x + 0.5 lies in [left.x, right.x).
            let first = max(0, Int((left.x - 0.5).rounded(.up)))
            let last = min(columns - 1, Int((right.x - 0.5).rounded(.up)) - 1)
            guard first <= last else { continue }
            let slope = (right.y - left.y) / (right.x - left.x)
            for column in first...last {
                let y = left.y + (CGFloat(column) + 0.5 - left.x) * slope
                top[column] = min(top[column] ?? y, y)
                bottom[column] = max(bottom[column] ?? y, y)
            }
        }

        guard let firstCovered = top.firstIndex(where: { $0 != nil }) else { return nil }
        var upper = [Int](repeating: 0, count: columns)
        var lower = [Int](repeating: 0, count: columns)
        // Columns left of the shape take the first covered column's edges; columns to the right
        // (or in a hole of an odd lasso) carry the last covered column's edges forward.
        var currentTop = top[firstCovered]!
        var currentBottom = bottom[firstCovered]!
        for column in 0..<columns {
            if let t = top[column], let b = bottom[column] {
                currentTop = t
                currentBottom = b
            }
            let u = min(max(Int(currentTop.rounded(.down)), 0), height)
            let l = min(max(Int(currentBottom.rounded(.up)), u), height)
            upper[column] = u
            lower[column] = l
        }
        guard zip(upper, lower).contains(where: { $0 < $1 }) else { return nil }
        return Band(upper: upper, lower: lower)
    }

    /// Splits `image` around the band `polygon` (in pixels) removes. `nil` if nothing would be
    /// removed or nothing would be left.
    public static func split(_ image: CGImage, removing polygon: [CGPoint]) -> Split? {
        guard let band = band(removing: polygon, columns: image.width, height: image.height) else { return nil }
        return split(image, band: band)
    }

    /// Splits `image` around `band`, which must be as wide as the image.
    public static func split(_ image: CGImage, band: Band) -> Split? {
        let width = image.width
        let height = image.height
        guard band.columns == width, width > 0, height > 0 else { return nil }

        let topHeight = band.upper.max() ?? 0
        let bottomStart = band.lower.min() ?? height
        let bottomHeight = height - bottomStart
        guard topHeight > 0 || bottomHeight > 0 else { return nil }
        // How far the bottom piece can move up before it touches the top piece in some column.
        let closing = zip(band.upper, band.lower).map { $1 - $0 }.min() ?? 0
        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!

        var top: CGImage?
        if topHeight > 0 {
            guard let context = RegionCompositor.makeContext(width: width, height: topHeight, colorSpace: space) else { return nil }
            context.clear(CGRect(x: 0, y: 0, width: width, height: topHeight))
            // Keep rows above each column's upper edge. Core Graphics is y-up: row r is at topHeight - r.
            let keep = stepPath(width: width, edge: band.upper.map { CGFloat(topHeight - $0) }, baseline: CGFloat(topHeight))
            context.addPath(keep)
            context.clip()
            context.draw(image, in: CGRect(x: 0, y: topHeight - height, width: width, height: height))
            top = context.makeImage()
        }

        var bottom: CGImage?
        if bottomHeight > 0 {
            guard let context = RegionCompositor.makeContext(width: width, height: bottomHeight, colorSpace: space) else { return nil }
            context.clear(CGRect(x: 0, y: 0, width: width, height: bottomHeight))
            // Keep rows at or below each column's lower edge. Source row r is at height - r.
            let keep = stepPath(width: width, edge: band.lower.map { CGFloat(height - $0) }, baseline: 0)
            context.addPath(keep)
            context.clip()
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            bottom = context.makeImage()
        }

        return Split(top: top, bottom: bottom, width: width, bottomRestingY: bottomStart - closing, colorSpace: space)
    }

    /// A closed path between a horizontal `baseline` and a per-column `edge`, both in Core
    /// Graphics (y-up) pixel coordinates. Runs of equal values become one segment.
    private static func stepPath(width: Int, edge: [CGFloat], baseline: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: baseline))
        var column = 0
        while column < width {
            var end = column + 1
            while end < width, edge[end] == edge[column] { end += 1 }
            path.addLine(to: CGPoint(x: CGFloat(column), y: edge[column]))
            path.addLine(to: CGPoint(x: CGFloat(end), y: edge[column]))
            column = end
        }
        path.addLine(to: CGPoint(x: CGFloat(width), y: baseline))
        path.closeSubpath()
        return path
    }

    /// The two pieces left after a cut, and where they sit.
    public struct Split: @unchecked Sendable {
        // CGImage and CGColorSpace are immutable and safe to share across threads.
        /// What was above the band (transparent below its edge), placed at y = 0. `nil` if the
        /// band started at the top of the image.
        public let top: CGImage?
        /// What was below the band (transparent above its edge). `nil` if the band reached the
        /// bottom of the image.
        public let bottom: CGImage?
        public let width: Int
        /// The bottom piece's y when the pieces are as close as they can be (gap 0).
        public let bottomRestingY: Int
        let colorSpace: CGColorSpace

        /// Whether there are two pieces that can be pulled apart.
        public var hasTwoPieces: Bool { top != nil && bottom != nil }

        public func bottomY(gap: Int) -> Int { bottomRestingY + max(gap, 0) }

        /// Height of the joined image with the pieces `gap` pixels further apart than resting.
        public func height(gap: Int) -> Int {
            let topHeight = top?.height ?? 0
            guard let bottom else { return topHeight }
            return max(topHeight, bottomY(gap: gap) + bottom.height)
        }

        /// The pieces drawn into one image, transparent wherever neither covers.
        public func joined(gap: Int) -> CGImage? {
            let height = height(gap: gap)
            guard height > 0, let context = RegionCompositor.makeContext(width: width, height: height, colorSpace: colorSpace) else {
                return nil
            }
            context.clear(CGRect(x: 0, y: 0, width: width, height: height))
            if let top {
                context.draw(top, in: CGRect(x: 0, y: height - top.height, width: width, height: top.height))
            }
            if let bottom {
                let y = bottomY(gap: gap)
                context.draw(bottom, in: CGRect(x: 0, y: height - y - bottom.height, width: width, height: bottom.height))
            }
            return context.makeImage()
        }
    }
}
