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
    /// Upper bound on strips per row. More is more selective but slower to compare.
    static let maxBuckets = 64
    /// Pixels read per strip and row. Content only moves vertically, so reading the same few
    /// columns in every frame is as good as reading all of them, and several times faster.
    static let samplesPerBucket = 8

    /// Strip means, row-major (`count × buckets`), in `precision` steps.
    let levels: [Int32]
    public let buckets: Int
    public let count: Int

    init(levels: [Int32], buckets: Int) {
        precondition(buckets > 0 && levels.count % buckets == 0)
        self.levels = levels
        self.buckets = buckets
        count = levels.count / buckets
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
        let step = max(1, columns / (buckets * Self.samplesPerBucket))
        var samples: [(column: Int, bucket: Int)] = []
        var bucketWidth = [Int32](repeating: 0, count: buckets)
        for column in stride(from: 0, to: columns, by: step) {
            let bucket = column * buckets / columns
            samples.append((column, bucket))
            bucketWidth[bucket] += 1
        }

        let pixels = data.bindMemory(to: UInt32.self, capacity: rowLength * height)
        var levels = [Int32](repeating: 0, count: height * buckets)
        var sums = [Int32](repeating: 0, count: buckets)
        // Bitmap memory starts with the top row; pixels are 0xAARRGGBB (premultiplied, little-endian).
        for row in 0..<height {
            let start = pixels + row * rowLength
            for index in 0..<buckets { sums[index] = 0 }
            for (column, bucket) in samples {
                let pixel = start[column]
                let red = Int32((pixel >> 16) & 0xFF), green = Int32((pixel >> 8) & 0xFF), blue = Int32(pixel & 0xFF)
                sums[bucket] += (red * 77 + green * 150 + blue * 29) >> 8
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

    /// The share of strips (0…1) that differ from the same strip of `other`.
    public func changedFraction(from other: RowSignature) -> Double {
        guard count == other.count, buckets == other.buckets, !levels.isEmpty else { return 1 }
        var changed = 0
        for index in levels.indices where abs(levels[index] - other.levels[index]) > Self.tolerance { changed += 1 }
        return Double(changed) / Double(levels.count)
    }
}

/// Finds how far content moved between two frames of the same region.
///
/// Only *cells* (one strip of one row) that changed in place count as evidence: whatever stayed put
/// (sticky headers and footers, sidebars, window edges, blank margins) says nothing about scrolling.
/// Of those, the ones on a vertical edge (text, borders, pictures) are sampled, and the shift that
/// explains most of them wins. Parts that changed on their own (a translucent toolbar, a video, a
/// hover effect) merely lower the score, instead of ruling out the right answer.
public enum ScrollOffsetFinder {

    public struct Match: Equatable, Sendable {
        /// How many pixel rows the content moved up (scrolling down); negative if it moved down.
        public let offset: Int
        /// A row of the newer frame, away from sticky or translucent edges, that shows the same
        /// content as row `seam + offset` of the older one: the place to join them.
        public let seam: Int
        /// How well the shift explains what changed: the share of compared evidence that agrees…
        public var agreement = 1.0
        /// …and the share of all the evidence that could be compared at all.
        public var coverage = 1.0

        /// Enough to believe in scrolling even though most of the frame is still where it was.
        var isStrong: Bool { agreement >= 0.75 && coverage >= 0.25 }
    }

    /// Share of the evidence a shift has to explain.
    private static let minimumRatio = 0.55
    private static let maximumSamples = 1_200
    /// Fewer changed edge cells than this is a blinking caret, not scrolling.
    private static let minimumSamples = 8

    /// The vertical distance, in pixel rows, that content moved up from `previous` to `next`.
    /// `0` means nothing moved, `nil` that the frames can't be lined up with confidence.
    public static func offset(previous: RowSignature, next: RowSignature, expected: Int? = nil) -> Int? {
        match(previous: previous, next: next, expected: expected)?.offset
    }

    /// The share (0…1) of `next`'s edges (text, borders, pictures) that are exactly where they were
    /// in `previous`. High when the content didn't scroll, even if a video or an animation in it
    /// changed; low once it scrolled, unless most of the frame is a static sidebar.
    static func stationaryShare(previous: RowSignature, next: RowSignature) -> Double {
        guard previous.count == next.count, previous.buckets == next.buckets else { return 0 }
        let tolerance = RowSignature.tolerance, buckets = next.buckets
        var edges = 0, stationary = 0
        previous.levels.withUnsafeBufferPointer { prev in
            next.levels.withUnsafeBufferPointer { new in
                for cell in buckets..<max(buckets, new.count) where abs(new[cell] - new[cell - buckets]) > tolerance {
                    edges += 1
                    if abs(new[cell] - prev[cell]) <= tolerance { stationary += 1 }
                }
            }
        }
        return edges == 0 ? 0 : Double(stationary) / Double(edges)
    }

    /// Lines two frames up. Among equally good fits, the one closest to `expected` wins — that
    /// matters for repetitive content such as tables.
    public static func match(previous: RowSignature, next: RowSignature, expected: Int? = nil) -> Match? {
        let rows = next.count, buckets = next.buckets
        guard previous.count == rows, previous.buckets == buckets, rows > 4 else { return nil }
        let tolerance = RowSignature.tolerance
        let limit = rows - max(4, rows / 16)

        return previous.levels.withUnsafeBufferPointer { prev -> Match? in
            next.levels.withUnsafeBufferPointer { new -> Match? in
                var changed = [Bool](repeating: false, count: rows * buckets)
                var newEdges: [Int] = [], previousEdges: [Int] = []
                var newEdge = changed, previousEdge = changed
                for cell in 0..<(rows * buckets) where abs(new[cell] - prev[cell]) > tolerance {
                    changed[cell] = true
                    guard cell >= buckets else { continue }
                    if abs(new[cell] - new[cell - buckets]) > tolerance {
                        newEdge[cell] = true
                        newEdges.append(cell)
                    }
                    if abs(prev[cell] - prev[cell - buckets]) > tolerance {
                        previousEdge[cell] = true
                        previousEdges.append(cell)
                    }
                }
                guard newEdges.count + previousEdges.count >= minimumSamples else {
                    return Match(offset: 0, seam: 0)
                }
                let newSamples = sampled(newEdges), previousSamples = sampled(previousEdges)
                let minimumPairs = max(minimumSamples, (newSamples.count + previousSamples.count) / 50)

                // Score every shift, in both directions: index = offset + limit.
                var ratios = [Double](repeating: 0, count: 2 * limit + 1)
                var matches = [Int](repeating: 0, count: 2 * limit + 1)
                var compared = [Int](repeating: 0, count: 2 * limit + 1)
                let cells = rows * buckets
                changed.withUnsafeBufferPointer { changed in
                    for offset in -limit...limit {
                        let shift = offset * buckets
                        var pairs = 0, matched = 0
                        for cell in newSamples {
                            let other = cell + shift
                            guard other >= 0, other < cells, changed[other] else { continue }
                            pairs += 1
                            if abs(new[cell] - prev[other]) <= tolerance { matched += 1 }
                        }
                        for other in previousSamples {
                            let cell = other - shift
                            guard cell >= 0, cell < cells, changed[cell] else { continue }
                            pairs += 1
                            if abs(new[cell] - prev[other]) <= tolerance { matched += 1 }
                        }
                        guard pairs >= minimumPairs else { continue }
                        ratios[offset + limit] = Double(matched) / Double(pairs)
                        matches[offset + limit] = matched
                        compared[offset + limit] = pairs
                    }
                }

                guard let best = ratios.max(), best >= minimumRatio else {
                    // Nothing to go on, e.g. a blank stretch of page. Trust the expected distance
                    // if the frames agree with it everywhere.
                    if let expected, expected > 0, expected <= limit,
                       (0..<((rows - expected) * buckets)).allSatisfy({
                           abs(new[$0] - prev[$0 + expected * buckets]) <= tolerance
                       }) {
                        return Match(offset: expected, seam: (rows - expected) / 2)
                    }
                    return nil
                }
                // Close seconds count as equally good (repetitive content), but only if they're
                // peaks of their own rather than the slope of a better fit next to them.
                let good = ratios.indices.filter { index in
                    guard ratios[index] >= best - 0.03 else { return false }
                    return (max(0, index - 3)...min(ratios.count - 1, index + 3))
                        .allSatisfy { ratios[$0] <= ratios[index] }
                }
                let chosen: Int?
                if let expected {
                    chosen = good.min { abs($0 - limit - expected) < abs($1 - limit - expected) }
                } else {
                    chosen = good.max { matches[$0] < matches[$1] }
                }
                guard let chosen else { return nil }
                let offset = chosen - limit

                // Join in the middle of the rows proven to show the same content.
                let overlap = max(0, -offset)..<min(rows, rows - offset)
                let shift = offset * buckets
                let proven = overlap.filter { row in
                    var pairs = 0, matched = 0
                    for cell in (row * buckets)..<((row + 1) * buckets)
                    where changed[cell] && changed[cell + shift] && (newEdge[cell] || previousEdge[cell + shift]) {
                        pairs += 1
                        if abs(new[cell] - prev[cell + shift]) <= tolerance { matched += 1 }
                    }
                    return pairs > 0 && matched * 5 >= pairs * 4
                }
                let seam = proven.isEmpty ? (overlap.lowerBound + overlap.upperBound) / 2 : proven[proven.count / 2]
                return Match(offset: offset, seam: seam, agreement: ratios[chosen],
                             coverage: Double(compared[chosen]) / Double(newSamples.count + previousSamples.count))
            }
        }
    }

    private static func sampled(_ cells: [Int]) -> [Int] {
        guard cells.count > maximumSamples else { return cells }
        return (0..<maximumSamples).map { cells[$0 * cells.count / maximumSamples] }
    }
}

/// Builds one tall image from successive frames of a region whose content scrolls (ARCHITECTURE.md
/// §3.2). Frames are added as they're captured. Each one replaces the image from its seam down, so
/// the image always ends with the latest frame: sticky headers come from the first frame, sticky
/// footers from the last, and translucent bars in between are never part of the result.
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
        /// Part of the frame changed on its own (a video, an animation, a hover effect), but most of
        /// it is where it was: nothing scrolled. It was skipped, like an unchanged frame.
        case disturbed
        /// The content is `rows` higher up than in the previous frame: it moved the other way. It was
        /// skipped; the previous frame is still the reference.
        case reversed(rows: Int)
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
    public private(set) var hasScrolled = false

    private var referenceSignature: RowSignature
    /// Above this share of edges in place, a frame counts as not scrolled unless there's strong
    /// evidence that it did.
    private static let stationaryLimit = 0.6
    /// Image row where the reference frame's first row sits.
    private var origin = 0
    private var slices: [CGImage]

    public init?(firstFrame: CGImage, maxHeight: Int, ignoredTrailingColumns: Int = 0) {
        guard let signature = RowSignature(image: firstFrame, ignoringTrailingColumns: ignoredTrailingColumns) else {
            return nil
        }
        width = firstFrame.width
        frameHeight = firstFrame.height
        self.maxHeight = max(maxHeight, firstFrame.height)
        self.ignoredTrailingColumns = ignoredTrailingColumns
        referenceSignature = signature
        height = firstFrame.height
        slices = [firstFrame]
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

        let match = ScrollOffsetFinder.match(previous: referenceSignature, next: signature, expected: expectedOffset)
        if match.map({ $0.offset != 0 && !$0.isStrong }) ?? true,
           ScrollOffsetFinder.stationaryShare(previous: referenceSignature, next: signature) >= Self.stationaryLimit {
            return .disturbed
        }
        guard let match else { return .lost }
        if match.offset < 0 { return .reversed(rows: -match.offset) }
        // Something blinked, but nothing scrolled.
        guard match.offset > 0 else { return .unchanged }

        let join = origin + match.offset + match.seam
        let count = min(frameHeight - match.seam, maxHeight - join)
        guard count > 0, let slice = Self.copyRows(of: frame, from: match.seam, count: count) else { return .lost }
        let oldHeight = height
        truncate(to: join)
        slices.append(slice)
        height = join + count
        origin += match.offset
        referenceSignature = signature
        hasScrolled = true
        isFull = height >= maxHeight
        return isFull ? .reachedLimit : .appended(rows: height - oldHeight)
    }

    /// Ends the image where `frame` ends, if that's a little above the last frame added. Scrolling by
    /// trackpad can overshoot the end of a page and bounce back; this removes the empty space seen
    /// meanwhile. `frame` is the content at rest.
    public mutating func trimOverscroll(restingFrame frame: CGImage) {
        guard hasScrolled, !isFull, frame.width == width, frame.height == frameHeight,
              let signature = signature(of: frame),
              let match = ScrollOffsetFinder.match(previous: referenceSignature, next: signature),
              match.offset < 0, match.isStrong, -match.offset <= frameHeight / 2, origin + match.offset >= 0,
              let slice = Self.copyRows(of: frame, from: match.seam, count: frameHeight - match.seam) else { return }
        let join = origin + match.offset + match.seam
        truncate(to: join)
        slices.append(slice)
        height = join + slice.height
        origin += match.offset
        referenceSignature = signature
    }

    /// Drops everything from image row `row` down.
    private mutating func truncate(to row: Int) {
        while height > row, let last = slices.popLast() {
            let top = height - last.height
            height = top
            // Copied rather than cropped: a crop would keep all of `last` in memory, and with many
            // frames a second that adds up to many times the size of the image.
            if top < row, let kept = Self.copyRows(of: last, from: 0, count: row - top) {
                slices.append(kept)
                height = row
            }
        }
    }

    /// The stitched image. Before anything scrolled, it's simply the first frame.
    public func makeImage() -> CGImage? {
        guard hasScrolled, let first = slices.first else { return slices.first }
        let space = first.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = RegionCompositor.makeContext(width: width, height: height, colorSpace: space) else {
            return nil
        }
        context.interpolationQuality = .none
        context.setBlendMode(.copy)
        var top = 0
        for slice in slices {
            context.draw(slice, in: CGRect(x: 0, y: height - top - slice.height, width: width, height: slice.height))
            top += slice.height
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
