// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import Foundation

/// A compact profile of every pixel row of a frame, used by scrolling capture to find where one
/// frame continues another.
///
/// Each row is split into vertical strips ("buckets") and the mean brightness of each strip is kept.
/// Rows are compared with a small tolerance rather than exactly: screen captures of the same
/// content are often not bit-identical once it has moved (colour conversion, dithering, text
/// re-rasterised at a new position), and exact comparison then fails on every row.
public struct RowSignature: Sendable {
    /// Fixed-point steps per brightness level (0…255).
    static let precision: Int32 = 4
    /// Two strips match when their mean brightness differs by at most this (4 of 255 levels).
    static let tolerance: Int32 = 4 * precision
    /// A row whose strips span less than this (8 levels) is treated as flat.
    static let detailThreshold: Int32 = 8 * precision
    /// Upper bound on strips per row. More is more selective but slower to compare.
    static let maxBuckets = 64

    /// Strip means, row-major (`count × buckets`), in `precision` steps.
    let levels: [Int32]
    public let buckets: Int
    /// `false` for rows of one flat colour. They match anywhere, so they prove nothing.
    public let detailed: [Bool]

    public var count: Int { detailed.count }

    init(levels: [Int32], buckets: Int) {
        precondition(buckets > 0 && levels.count % buckets == 0)
        self.levels = levels
        self.buckets = buckets
        let rows = levels.count / buckets
        detailed = (0..<rows).map { row in
            let slice = levels[(row * buckets)..<((row + 1) * buckets)]
            return (slice.max()! - slice.min()!) > Self.detailThreshold
        }
    }

    /// - Parameter ignoringTrailingColumns: pixels at the right edge left out of the profile.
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
        let buckets = min(Self.maxBuckets, columns)
        var bucketOf = [Int](repeating: 0, count: columns)
        var bucketWidth = [Int32](repeating: 0, count: buckets)
        for column in 0..<columns {
            let bucket = column * buckets / columns
            bucketOf[column] = bucket
            bucketWidth[bucket] += 1
        }

        let pixels = data.bindMemory(to: UInt32.self, capacity: rowLength * height)
        var levels = [Int32](repeating: 0, count: height * buckets)
        var sums = [Int32](repeating: 0, count: buckets)
        // Bitmap memory starts with the top row; pixels are 0xAARRGGBB (premultiplied, little-endian).
        for row in 0..<height {
            let start = pixels + row * rowLength
            for index in 0..<buckets { sums[index] = 0 }
            for column in 0..<columns {
                let pixel = start[column]
                let red = Int32((pixel >> 16) & 0xFF), green = Int32((pixel >> 8) & 0xFF), blue = Int32(pixel & 0xFF)
                sums[bucketOf[column]] += (red * 77 + green * 150 + blue * 29) >> 8
            }
            let base = row * buckets
            for index in 0..<buckets {
                levels[base + index] = sums[index] * Self.precision / bucketWidth[index]
            }
        }
        self.init(levels: levels, buckets: buckets)
    }

    /// Whether every row matches the same row of `other`: the screen hasn't changed.
    public func isSimilar(to other: RowSignature) -> Bool {
        guard count == other.count, buckets == other.buckets else { return false }
        return levels.withUnsafeBufferPointer { a in
            other.levels.withUnsafeBufferPointer { b in
                for index in 0..<a.count where abs(a[index] - b[index]) > Self.tolerance { return false }
                return true
            }
        }
    }

    /// Whether `row` of `self` matches `otherRow` of `other`, comparing only the strips in `mask`.
    static func rowsMatch(_ a: UnsafeBufferPointer<Int32>, _ rowA: Int, _ b: UnsafeBufferPointer<Int32>, _ rowB: Int,
                          buckets: Int, mask: UnsafeBufferPointer<Bool>) -> Bool {
        let baseA = rowA * buckets, baseB = rowB * buckets
        for index in 0..<buckets where mask[index] {
            if abs(a[baseA + index] - b[baseB + index]) > tolerance { return false }
        }
        return true
    }
}

/// Finds how far content moved between two frames of the same region.
public enum ScrollOffsetFinder {

    /// The vertical distance, in pixel rows, that content inside `band` moved *up* from `previous`
    /// to `next` (scrolling down), or `nil` if the two frames can't be lined up with confidence.
    /// `0` means nothing moved.
    ///
    /// Rows outside `band` (sticky headers and footers) are ignored, and so are vertical strips
    /// that didn't change at all (a sidebar or window edge next to the content that scrolls). A
    /// few differing rows are tolerated (a blinking caret, an animated spinner). Among equally good
    /// fits, the one closest to `expected` wins — that matters for repetitive content such as tables.
    public static func offset(previous: RowSignature, next: RowSignature, band: Range<Int>,
                              expected: Int? = nil) -> Int? {
        guard previous.count == next.count, previous.buckets == next.buckets,
              band.lowerBound >= 0, band.upperBound <= next.count, band.count > 0 else { return nil }
        let size = band.count
        // At least an eighth of the band must overlap for a match to count.
        let minimumOverlap = max(4, size / 8)
        let minimumMatches = min(4, size)
        guard size >= minimumOverlap else { return nil }

        let buckets = next.buckets
        var mask = movingBuckets(previous: previous, next: next, band: band)
        // Nothing changed inside the band: compare everything, so repetitive content can still be
        // told apart by `expected` (and identical frames come out as 0).
        if !mask.contains(true) { mask = [Bool](repeating: true, count: buckets) }
        let detailed = detailedRows(of: next, mask: mask)

        return previous.levels.withUnsafeBufferPointer { prev in
            next.levels.withUnsafeBufferPointer { nextLevels in
                mask.withUnsafeBufferPointer { mask in
                    func match(_ previousRow: Int, _ nextRow: Int) -> Bool {
                        RowSignature.rowsMatch(prev, previousRow, nextLevels, nextRow, buckets: buckets, mask: mask)
                    }

                    struct Fit { let offset: Int; let matches: Int; let ratio: Double }
                    var fits: [Fit] = []

                    for offset in 0...(size - minimumOverlap) {
                        let overlap = size - offset
                        let budget = max(1, overlap / 10)
                        var matches = 0, mismatches = 0
                        for row in band.lowerBound..<(band.upperBound - offset) {
                            if match(row + offset, row) {
                                if detailed[row] { matches += 1 }
                            } else {
                                mismatches += 1
                                if mismatches > budget { break }
                            }
                        }
                        guard mismatches <= budget, matches >= minimumMatches else { continue }
                        fits.append(Fit(offset: offset, matches: matches,
                                        ratio: Double(matches) / Double(matches + mismatches)))
                    }

                    guard let bestRatio = fits.map(\.ratio).max() else {
                        // Nothing detailed to go on (e.g. a blank stretch of page). Trust the
                        // expected distance if the frames agree with it.
                        if let expected, expected > 0, expected <= size - minimumOverlap,
                           (band.lowerBound..<(band.upperBound - expected)).allSatisfy({ match($0 + expected, $0) }) {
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
            }
        }
    }

    /// How many rows at the top and at the bottom are the same in both frames — sticky headers,
    /// toolbars and footers that stay put while the content between them scrolls. Each is capped
    /// at `maxFraction` of the height so there's always a band left to scroll.
    public static func staticEdges(previous: RowSignature, next: RowSignature,
                                   maxFraction: Double = 0.4) -> (top: Int, bottom: Int) {
        let count = min(previous.count, next.count)
        guard previous.buckets == next.buckets else { return (0, 0) }
        let cap = Int(Double(count) * maxFraction)
        let all = [Bool](repeating: true, count: next.buckets)
        return previous.levels.withUnsafeBufferPointer { a in
            next.levels.withUnsafeBufferPointer { b in
                all.withUnsafeBufferPointer { mask in
                    func same(_ row: Int) -> Bool {
                        RowSignature.rowsMatch(a, row, b, row, buckets: next.buckets, mask: mask)
                    }
                    var top = 0
                    while top < cap, same(top) { top += 1 }
                    var bottom = 0
                    while bottom < cap, same(count - 1 - bottom) { bottom += 1 }
                    return (top, bottom)
                }
            }
        }
    }

    /// The vertical strips that changed between the two frames within `band`. Strips that stayed
    /// the same (a sidebar, a window border, blank margins) carry no information about scrolling
    /// and would stop the rest from lining up, so they're left out of the comparison.
    static func movingBuckets(previous: RowSignature, next: RowSignature, band: Range<Int>) -> [Bool] {
        let buckets = next.buckets
        let threshold = max(1, band.count / 50)
        var changed = [Int](repeating: 0, count: buckets)
        previous.levels.withUnsafeBufferPointer { a in
            next.levels.withUnsafeBufferPointer { b in
                for row in band {
                    let base = row * buckets
                    for index in 0..<buckets where abs(a[base + index] - b[base + index]) > RowSignature.tolerance {
                        changed[index] += 1
                    }
                }
            }
        }
        return changed.map { $0 >= threshold }
    }

    /// Rows of `signature` with detail inside the strips in `mask`. With very few strips to look
    /// at, the whole row decides.
    static func detailedRows(of signature: RowSignature, mask: [Bool]) -> [Bool] {
        let indices = mask.indices.filter { mask[$0] }
        guard indices.count >= 4 else { return signature.detailed }
        let buckets = signature.buckets
        return (0..<signature.count).map { row in
            let base = row * buckets
            var low = Int32.max, high = Int32.min
            for index in indices {
                let value = signature.levels[base + index]
                low = min(low, value)
                high = max(high, value)
            }
            return high - low > RowSignature.detailThreshold
        }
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
        /// The content moved the other way (up) since the previous frame. It was skipped; the
        /// previous frame is still the reference.
        case reversed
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
    /// whether the screen has settled without profiling each frame twice.
    public func signature(of frame: CGImage) -> RowSignature? {
        RowSignature(image: frame, ignoringTrailingColumns: ignoredTrailingColumns)
    }

    /// Lines `frame` up with the previous one and keeps the rows it reveals.
    /// - Parameter expectedOffset: how many pixel rows the content should have moved, if known.
    public mutating func add(_ frame: CGImage, signature: RowSignature? = nil, expectedOffset: Int? = nil) -> Step {
        guard !isFull else { return .reachedLimit }
        guard frame.width == width, frame.height == frameHeight,
              let signature = signature ?? self.signature(of: frame) else { return .lost }
        if signature.isSimilar(to: referenceSignature) { return .unchanged }

        let candidateEdges = edges ?? ScrollOffsetFinder.staticEdges(previous: referenceSignature, next: signature)
        let band = candidateEdges.top..<(frameHeight - candidateEdges.bottom)
        guard let offset = ScrollOffsetFinder.offset(previous: referenceSignature, next: signature,
                                                     band: band, expected: expectedOffset) else {
            // Tell scrolling the wrong way apart from scrolling too far, so the caller can react.
            if let back = ScrollOffsetFinder.offset(previous: signature, next: referenceSignature, band: band),
               back > 0 {
                return .reversed
            }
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
