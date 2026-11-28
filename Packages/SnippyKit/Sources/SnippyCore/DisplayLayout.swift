// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics

/// The arrangement of all displays, and conversions between global points and image pixels when
/// a region spans displays with different scales (e.g. a Retina laptop next to a 1× monitor).
///
/// A region's output image uses the **largest** scale among the displays it touches, so nothing
/// from a Retina display is ever thrown away; pieces from lower-scale displays are enlarged with
/// nearest-neighbour sampling (a 1× pixel becomes an exact 2×2 block).
public struct DisplayLayout: Sendable, Equatable {

    public let displays: [DisplayDescriptor]

    public init(displays: [DisplayDescriptor]) {
        self.displays = displays
    }

    /// One display's contribution to a region image.
    public struct Piece: Sendable, Equatable {
        public let display: DisplayDescriptor
        /// Source rectangle inside that display's captured image (pixels, origin top-left).
        public let sourcePixels: CGRect
        /// Where it goes in the output image (pixels, origin top-left).
        public let destinationPixels: CGRect
    }

    /// Bounding box of every display (Cocoa global points).
    public var unionFrame: CGRect {
        displays.reduce(CGRect.null) { $0.union($1.frame) }
    }

    public var primaryDisplayHeight: CGFloat { ScreenGeometry.primaryDisplayHeight(in: displays) }

    /// Displays that overlap `rect` by a non-zero area.
    public func displays(intersecting rect: CGRect) -> [DisplayDescriptor] {
        displays.filter {
            let overlap = $0.frame.intersection(rect)
            return !overlap.isNull && overlap.width > 0 && overlap.height > 0
        }
    }

    /// Scale of the output image for a region: the largest scale it touches (1 if none).
    public func outputScale(for rect: CGRect) -> CGFloat {
        displays(intersecting: rect).map(\.scale).max() ?? 1
    }

    /// Pixel size of the image produced for `rect`.
    public func pixelSize(for rect: CGRect) -> (width: Int, height: Int) {
        ScreenGeometry.pixelSize(of: rect.size, scale: outputScale(for: rect))
    }

    /// The display whose area of overlap with `rect` is largest; it names the capture's source.
    public func dominantDisplay(for rect: CGRect) -> DisplayDescriptor? {
        displays(intersecting: rect).max {
            let a = $0.frame.intersection(rect), b = $1.frame.intersection(rect)
            return a.width * a.height < b.width * b.height
        }
    }

    /// Splits a global rect into per-display pieces.
    public func pieces(for rect: CGRect) -> [Piece] {
        let scale = outputScale(for: rect)
        return displays(intersecting: rect).compactMap { display in
            guard let source = ScreenGeometry.pixelRect(forGlobalRect: rect, on: display) else { return nil }
            let overlap = rect.intersection(display.frame)
            let destination = CGRect(x: (overlap.minX - rect.minX) * scale,
                                     y: (rect.maxY - overlap.maxY) * scale,
                                     width: overlap.width * scale,
                                     height: overlap.height * scale)
            return Piece(display: display, sourcePixels: source,
                         destinationPixels: ScreenGeometry.snapOutward(destination))
        }
    }

    /// Converts a global point to a pixel position in `display`'s captured image (origin top-left).
    public static func imagePixel(forGlobal point: CGPoint, on display: DisplayDescriptor) -> CGPoint {
        CGPoint(x: (point.x - display.frame.minX) * display.scale,
                y: (display.frame.maxY - point.y) * display.scale)
    }

    /// Inverse of `imagePixel(forGlobal:on:)`.
    public static func globalPoint(forImagePixel pixel: CGPoint, on display: DisplayDescriptor) -> CGPoint {
        CGPoint(x: display.frame.minX + pixel.x / display.scale,
                y: display.frame.maxY - pixel.y / display.scale)
    }
}

/// Builds region images from per-display captures.
public enum RegionCompositor {

    /// Crops (and, across displays, stitches) the pixels of `rect` from `images`, keyed by display
    /// ID. Areas not covered by any display stay transparent. Returns the image and its scale.
    public static func compose(rect: CGRect, layout: DisplayLayout,
                               images: [UInt32: CGImage]) -> (image: CGImage, scale: CGFloat)? {
        let pieces = layout.pieces(for: rect)
        guard !pieces.isEmpty else { return nil }
        let scale = layout.outputScale(for: rect)
        let size = layout.pixelSize(for: rect)

        // Fast path: entirely on one display at its native scale → a plain crop, bit-exact.
        if pieces.count == 1, let piece = pieces.first, piece.display.scale == scale,
           piece.destinationPixels == CGRect(x: 0, y: 0, width: CGFloat(size.width), height: CGFloat(size.height)),
           let source = images[piece.display.id],
           let cropped = source.cropping(to: fitted(piece.sourcePixels, to: source)) {
            return (cropped, scale)
        }

        let colorSpace = pieces.lazy.compactMap { images[$0.display.id]?.colorSpace }.first
            ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = makeContext(width: size.width, height: size.height, colorSpace: colorSpace) else { return nil }
        context.interpolationQuality = .none
        for piece in pieces {
            guard let source = images[piece.display.id],
                  let cropped = source.cropping(to: fitted(piece.sourcePixels, to: source)) else { continue }
            context.draw(cropped, in: flipped(piece.destinationPixels, canvasHeight: CGFloat(size.height)))
        }
        guard let image = context.makeImage() else { return nil }
        return (image, scale)
    }

    /// An RGBA bitmap context (premultiplied, top-left drawing helpers expect `flipped`).
    public static func makeContext(width: Int, height: Int, colorSpace: CGColorSpace) -> CGContext? {
        let space = colorSpace.model == .rgb ? colorSpace : CGColorSpace(name: CGColorSpace.sRGB)!
        return CGContext(data: nil, width: max(width, 1), height: max(height, 1), bitsPerComponent: 8,
                         bytesPerRow: 0, space: space,
                         bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }

    /// Converts a top-left-origin rect to Core Graphics' bottom-left origin.
    public static func flipped(_ rect: CGRect, canvasHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: canvasHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Clamps a crop rect to an image that may be slightly smaller than expected (the system can
    /// deliver a capture a pixel short when a display uses a scaled resolution).
    private static func fitted(_ rect: CGRect, to image: CGImage) -> CGRect {
        rect.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
}
