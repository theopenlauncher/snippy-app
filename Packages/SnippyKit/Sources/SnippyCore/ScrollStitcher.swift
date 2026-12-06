// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import Foundation

/// A fingerprint of every pixel row of a frame. Two rows with the same hash are (as good as
/// certainly) identical, which is how scrolling capture finds where one frame continues another.
public struct RowSignature: Sendable, Equatable {
    public let hashes: [UInt64]
    /// `false` for rows of one flat colour. They match anywhere, so they prove nothing.
    public let detailed: [Bool]

    public var count: Int { hashes.count }

    public init(hashes: [UInt64], detailed: [Bool]) {
        precondition(hashes.count == detailed.count)
        self.hashes = hashes
        self.detailed = detailed
    }

    /// - Parameter ignoringTrailingColumns: pixels at the right edge left out of the hashes.
    ///   macOS overlay scroll bars appear there while content scrolls, which would otherwise make
    ///   every row differ.
    public init?(image: CGImage, ignoringTrailingColumns: Int = 0) {
        let width = image.width, height = image.height
        guard width > 0, height > 0,
              let context = RegionCompositor.makeContext(width: width, height: height,
                                                         colorSpace: image.colorSpace
                                                             ?? CGColorSpace(name: CGColorSpace.sRGB)!)
        else { return nil }
        context.interpolationQuality = .none
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return nil }

        let rowLength = context.bytesPerRow / 4
        let columns = max(1, width - min(max(ignoringTrailingColumns, 0), width - 1))
        let pixels = data.bindMemory(to: UInt32.self, capacity: rowLength * height)
        var hashes = [UInt64](repeating: 0, count: height)
        var detailed = [Bool](repeating: false, count: height)
        // Bitmap memory starts with the top row.
        for row in 0..<height {
            let start = pixels + row * rowLength
            let first = start[0]
            var hash: UInt64 = 0xCBF2_9CE4_8422_2325 // FNV-1a, one pixel at a time
            var varied = false
            for column in 0..<columns {
                let pixel = start[column]
                hash = (hash ^ UInt64(pixel)) &* 0x0000_0100_0000_01B3
                if pixel != first { varied = true }
            }
            hashes[row] = hash
            detailed[row] = varied
        }
        self.init(hashes: hashes, detailed: detailed)
    }
}

/// Finds how far content moved between two frames of the same region.
public enum ScrollOffsetFinder {

    /// The vertical distance, in pixel rows, that content inside `band` moved *up* from `previous`
    /// to `next` (scrolling down), or `nil` if the two frames can't be lined up with confidence.
    /// `0` means nothing moved.
    ///
    /// Rows outside `band` (sticky headers and footers) are ignored. A few differing rows are
    /// tolerated (a blinking caret, an animated spinner). Among equally good fits, the one closest
    /// to `expected` wins — that matters for repetitive content such as tables.
    public static func offset(previous: RowSignature, next: RowSignature, band: Range<Int>,
                              expected: Int? = nil) -> Int? {
        guard previous.count == next.count, band.lowerBound >= 0, band.upperBound <= next.count,
              band.count > 0 else { return nil }
        let size = band.count
        // At least an eighth of the band must overlap for a match to count.
        let minimumOverlap = max(4, size / 8)
        let minimumMatches = min(4, size)
        guard size >= minimumOverlap else { return nil }

        struct Fit { let offset: Int; let matches: Int; let ratio: Double }
        var fits: [Fit] = []

        for offset in 0...(size - minimumOverlap) {
            let overlap = size - offset
            let budget = max(1, overlap / 10)
            var matches = 0, mismatches = 0
            for row in band.lowerBound..<(band.upperBound - offset) {
                if previous.hashes[row + offset] == next.hashes[row] {
                    if next.detailed[row] { matches += 1 }
                } else {
                    mismatches += 1
                    if mismatches > budget { break }
                }
            }
            guard mismatches <= budget, matches >= minimumMatches else { continue }
            fits.append(Fit(offset: offset, matches: matches, ratio: Double(matches) / Double(matches + mismatches)))
        }

        guard let bestRatio = fits.map(\.ratio).max() else {
            // Nothing detailed to go on (e.g. a blank stretch of page). Trust the expected distance
            // if the frames agree with it.
            if let expected, expected > 0, expected <= size - minimumOverlap,
               (band.lowerBound..<(band.upperBound - expected))
                .allSatisfy({ previous.hashes[$0 + expected] == next.hashes[$0] }) {
                return expected
            }
            return nil
        }
        let good = fits.filter { $0.ratio >= bestRatio - 0.02 }
        if let expected {
            return good.min { abs($0.offset - expected) < abs($1.offset - expected) }?.offset
        }
        // Without a hint, the fit with the most evidence (the largest overlap) wins.
        return good.max { $0.matches < $1.matches }?.offset
    }

    /// How many rows at the top and at the bottom are identical in both frames — sticky headers,
    /// toolbars and footers that stay put while the content between them scrolls. Each is capped
    /// at `maxFraction` of the height so there's always a band left to scroll.
    public static func staticEdges(previous: RowSignature, next: RowSignature,
                                   maxFraction: Double = 0.4) -> (top: Int, bottom: Int) {
        let count = min(previous.count, next.count)
        let cap = Int(Double(count) * maxFraction)
        var top = 0
        while top < cap, previous.hashes[top] == next.hashes[top] { top += 1 }
        var bottom = 0
        while bottom < cap, previous.hashes[count - 1 - bottom] == next.hashes[count - 1 - bottom] { bottom += 1 }
        return (top, bottom)
    }
}

/// Builds one tall image from successive frames of a region whose content scrolls (ARCHITECTURE.md
/// §3.2). Frames are added as they're captured; only the newly revealed rows of each are kept, so
/// memory stays close to the size of the final image.
///
/// Sticky headers and footers are detected on the first frame that moved and appear once: the
/// header at the top (from the first frame) and the footer at the bottom (from the last).
public struct ScrollStitcher: @unchecked Sendable {
    // CGImage is immutable and safe to share across threads.

    public enum Step: Equatable, Sendable {
        /// New rows were added.
        case appended(rows: Int)
        /// Nothing moved since the last frame.
        case unchanged
        /// The frame couldn't be lined up with the previous one (scrolled too far at once, or the
        /// content changed). It was skipped; the previous frame is still the reference.
        case lost
        /// The image reached `maxHeight`; further frames are ignored.
        case reachedLimit
    }

    public let width: Int
    public let frameHeight: Int
    public let maxHeight: Int
    /// Pixel columns at the right edge ignored when comparing frames.
    public let ignoredTrailingColumns: Int

    /// Rows in the image so far.
    public private(set) var height: Int
    public private(set) var isFull = false
    /// Whether anything scrolled at all.
    public var hasScrolled: Bool { edges != nil }

    private var reference: CGImage
    private var referenceSignature: RowSignature
    private var edges: (top: Int, bottom: Int)?
    private var slices: [CGImage] = []

    public init?(firstFrame: CGImage, maxHeight: Int, ignoredTrailingColumns: Int = 0) {
        guard let signature = RowSignature(image: firstFrame, ignoringTrailingColumns: ignoredTrailingColumns) else {
            return nil
        }
        width = firstFrame.width
        frameHeight = firstFrame.height
        self.maxHeight = max(maxHeight, firstFrame.height)
        self.ignoredTrailingColumns = ignoredTrailingColumns
        reference = firstFrame
        referenceSignature = signature
        height = firstFrame.height
    }

    /// The signature `add` compares with, computed the same way. Exposed so callers can tell
    /// whether the screen has settled without hashing twice.
    public func signature(of frame: CGImage) -> RowSignature? {
        RowSignature(image: frame, ignoringTrailingColumns: ignoredTrailingColumns)
    }

    /// Lines `frame` up with the previous one and keeps the rows it reveals.
    /// - Parameter expectedOffset: how many pixel rows the content should have moved, if known.
    public mutating func add(_ frame: CGImage, signature: RowSignature? = nil, expectedOffset: Int? = nil) -> Step {
        guard !isFull else { return .reachedLimit }
        guard frame.width == width, frame.height == frameHeight,
              let signature = signature ?? self.signature(of: frame) else { return .lost }
        if signature.hashes == referenceSignature.hashes { return .unchanged }

        let candidateEdges = edges ?? ScrollOffsetFinder.staticEdges(previous: referenceSignature, next: signature)
        let band = candidateEdges.top..<(frameHeight - candidateEdges.bottom)
        guard let offset = ScrollOffsetFinder.offset(previous: referenceSignature, next: signature,
                                                     band: band, expected: expectedOffset) else {
            return .lost
        }
        guard offset > 0 else {
            // Only the content outside the band changed (e.g. a hover effect in the header).
            reference = frame
            referenceSignature = signature
            return .unchanged
        }

        if edges == nil {
            // First real movement: the sticky edges are now known, so the first frame can be cut.
            edges = candidateEdges
            let firstPart = frameHeight - candidateEdges.bottom
            guard let head = Self.copyRows(of: reference, from: 0, count: firstPart) else { return .lost }
            slices.append(head)
            height = firstPart
        }

        let bottom = frameHeight - candidateEdges.bottom
        let footer = candidateEdges.bottom
        var rows = offset
        // Leave room for the footer that's added at the end.
        let room = maxHeight - footer - height
        if rows >= room {
            rows = max(room, 0)
            isFull = true
        }
        if rows > 0, let slice = Self.copyRows(of: frame, from: bottom - offset, count: rows) {
            slices.append(slice)
            height += rows
        }
        reference = frame
        referenceSignature = signature
        return isFull ? .reachedLimit : .appended(rows: rows)
    }

    /// Height of the part that scrolls (the frame minus sticky edges), once known.
    public var scrollingBandHeight: Int { frameHeight - (edges.map { $0.top + $0.bottom } ?? 0) }

    /// Final height including the footer that `makeImage` adds.
    public var finalHeight: Int { height + (edges?.bottom ?? 0) }

    /// The stitched image. Before anything scrolled, it's simply the first frame.
    public func makeImage() -> CGImage? {
        guard let edges else { return reference }
        var parts = slices
        if edges.bottom > 0,
           let footer = Self.copyRows(of: reference, from: frameHeight - edges.bottom, count: edges.bottom) {
            parts.append(footer)
        }
        let total = parts.reduce(0) { $0 + $1.height }
        let space = reference.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = RegionCompositor.makeContext(width: width, height: total, colorSpace: space) else {
            return nil
        }
        context.interpolationQuality = .none
        context.setBlendMode(.copy)
        var top = 0
        for part in parts {
            context.draw(part, in: CGRect(x: 0, y: total - top - part.height, width: width, height: part.height))
            top += part.height
        }
        return context.makeImage()
    }

    /// Copies rows `[from, from + count)` (top-left origin) into a new image, so the slice doesn't
    /// keep the whole frame alive.
    static func copyRows(of image: CGImage, from row: Int, count: Int) -> CGImage? {
        guard count > 0, row >= 0, row + count <= image.height,
              let cropped = image.cropping(to: CGRect(x: 0, y: row, width: image.width, height: count)),
              let context = RegionCompositor.makeContext(width: image.width, height: count,
                                                         colorSpace: image.colorSpace
                                                             ?? CGColorSpace(name: CGColorSpace.sRGB)!)
        else { return nil }
        context.interpolationQuality = .none
        context.setBlendMode(.copy)
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: image.width, height: count))
        return context.makeImage()
    }
}

/// Maximum lengths offered for scrolling capture, in pixels.
public enum ScrollCaptureLimit {
    public static let options: [Int] = [10_000, 20_000, 40_000]
    public static let defaultPixels = 20_000

    public static func sanitized(_ pixels: Int) -> Int {
        options.contains(pixels) ? pixels : defaultPixels
    }

    public static func title(_ pixels: Int) -> String {
        "\(pixels.formatted(.number.grouping(.automatic))) pixels"
    }
}
