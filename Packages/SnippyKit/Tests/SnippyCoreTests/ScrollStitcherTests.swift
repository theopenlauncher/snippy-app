// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import XCTest
@testable import SnippyCore

final class ScrollStitcherTests: XCTestCase {

    // MARK: - Fixtures

    private let width = 48

    /// A deterministic "page": every row a different pattern, with a few flat (blank) rows.
    private func pageRows(_ count: Int, seed: UInt32 = 1) -> [[UInt32]] {
        var state = seed
        func next() -> UInt32 {
            state = state &* 1_664_525 &+ 1_013_904_223
            return state
        }
        return (0..<count).map { row in
            if row % 17 == 5 { return Array(repeating: 0xFFFF_FFFF, count: width) } // blank line
            return (0..<width).map { _ in 0xFF00_0000 | (next() & 0x00FF_FFFF) }
        }
    }

    private func image(_ rows: [[UInt32]]) -> CGImage {
        var pixels = rows.flatMap { $0 }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        return pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: width, height: rows.count, bitsPerComponent: 8,
                                    bytesPerRow: width * 4, space: space,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                        | CGBitmapInfo.byteOrder32Little.rawValue)!
            return context.makeImage()!
        }
    }

    private func rows(of image: CGImage) -> [[UInt32]] {
        let context = RegionCompositor.makeContext(width: image.width, height: image.height,
                                                   colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let stride = context.bytesPerRow / 4
        let pixels = context.data!.bindMemory(to: UInt32.self, capacity: stride * image.height)
        return (0..<image.height).map { row in (0..<image.width).map { pixels[row * stride + $0] } }
    }

    /// One frame of a viewport scrolled to `position`, with optional sticky header and footer.
    private func frame(page: [[UInt32]], position: Int, viewport: Int,
                       header: [[UInt32]] = [], footer: [[UInt32]] = []) -> CGImage {
        image(header + Array(page[position..<(position + viewport)]) + footer)
    }

    // MARK: - Offsets

    func testFindsOffsetBetweenTwoFrames() {
        let page = pageRows(400)
        let a = RowSignature(image: frame(page: page, position: 0, viewport: 120))!
        let b = RowSignature(image: frame(page: page, position: 45, viewport: 120))!
        XCTAssertEqual(ScrollOffsetFinder.offset(previous: a, next: b), 45)
    }

    func testNoMovementIsZero() {
        let page = pageRows(200)
        let a = RowSignature(image: frame(page: page, position: 10, viewport: 100))!
        XCTAssertEqual(ScrollOffsetFinder.offset(previous: a, next: a), 0)
    }

    func testJumpWithoutOverlapIsLost() {
        let page = pageRows(500)
        let a = RowSignature(image: frame(page: page, position: 0, viewport: 100))!
        let b = RowSignature(image: frame(page: page, position: 300, viewport: 100))!
        XCTAssertNil(ScrollOffsetFinder.offset(previous: a, next: b))
    }

    func testScrollingUpIsNotMistakenForDown() {
        let page = pageRows(400)
        let a = RowSignature(image: frame(page: page, position: 100, viewport: 100))!
        let b = RowSignature(image: frame(page: page, position: 60, viewport: 100))!
        XCTAssertEqual(ScrollOffsetFinder.offset(previous: a, next: b), -40)
    }

    func testExpectedOffsetBreaksTiesInRepetitiveContent() {
        // A page that repeats every 20 rows scrolled by 50 fits at 10, 30, 50…; the expected distance decides.
        let unit = pageRows(20, seed: 7)
        let page = Array(repeating: unit, count: 20).flatMap { $0 }
        let a = RowSignature(image: frame(page: page, position: 0, viewport: 100))!
        let b = RowSignature(image: frame(page: page, position: 50, viewport: 100))!
        XCTAssertEqual(ScrollOffsetFinder.offset(previous: a, next: b, expected: 48), 50)
    }

    func testIgnoredTrailingColumnsHideScrollBar() {
        let page = pageRows(300)
        var shifted = Array(page[30..<130])
        // An overlay scroll bar appears in the last 4 columns of the second frame.
        for row in shifted.indices { for column in (width - 4)..<width { shifted[row][column] = 0xFF80_8080 } }
        let a = RowSignature(image: frame(page: page, position: 0, viewport: 100), ignoringTrailingColumns: 4)!
        let b = RowSignature(image: image(shifted), ignoringTrailingColumns: 4)!
        XCTAssertEqual(ScrollOffsetFinder.offset(previous: a, next: b), 30)
    }

    // MARK: - Stitching

    func testStitchesWholePage() {
        let page = pageRows(500)
        let viewport = 120
        let positions = [0, 50, 113, 170, 240, 300, 350, 380]
        var stitcher = ScrollStitcher(firstFrame: frame(page: page, position: 0, viewport: viewport), maxHeight: 10_000)!
        for position in positions.dropFirst() {
            if case .lost = stitcher.add(frame(page: page, position: position, viewport: viewport)) {
                XCTFail("lost at \(position)")
            }
        }
        let result = stitcher.makeImage()!
        XCTAssertEqual(result.width, width)
        XCTAssertEqual(rows(of: result), Array(page[0..<(380 + viewport)]))
    }

    func testStickyHeaderAndFooterAppearOnce() {
        let page = pageRows(400)
        let header = pageRows(14, seed: 5), footer = pageRows(10, seed: 6)
        let viewport = 100
        var stitcher = ScrollStitcher(firstFrame: frame(page: page, position: 0, viewport: viewport,
                                                        header: header, footer: footer), maxHeight: 10_000)!
        for position in [60, 120, 180, 240, 300] {
            XCTAssertNotEqual(stitcher.add(frame(page: page, position: position, viewport: viewport,
                                                 header: header, footer: footer)), .lost)
        }
        let result = stitcher.makeImage()!
        XCTAssertEqual(rows(of: result), header + Array(page[0..<400]) + footer)
        XCTAssertEqual(stitcher.height, result.height)
    }

    func testUnchangedAndLostFramesAreSkipped() {
        let page = pageRows(600)
        let viewport = 100
        var stitcher = ScrollStitcher(firstFrame: frame(page: page, position: 0, viewport: viewport), maxHeight: 10_000)!
        XCTAssertEqual(stitcher.add(frame(page: page, position: 0, viewport: viewport)), .unchanged)
        XCTAssertEqual(stitcher.add(frame(page: page, position: 400, viewport: viewport)), .lost)
        XCTAssertEqual(stitcher.add(frame(page: page, position: 50, viewport: viewport)), .appended(rows: 50))
        XCTAssertEqual(rows(of: stitcher.makeImage()!), Array(page[0..<150]))
    }

    func testStopsAtMaximumHeight() {
        let page = pageRows(800)
        let viewport = 100
        var stitcher = ScrollStitcher(firstFrame: frame(page: page, position: 0, viewport: viewport), maxHeight: 230)!
        XCTAssertEqual(stitcher.add(frame(page: page, position: 80, viewport: viewport)), .appended(rows: 80))
        XCTAssertEqual(stitcher.add(frame(page: page, position: 160, viewport: viewport)), .reachedLimit)
        XCTAssertEqual(stitcher.add(frame(page: page, position: 240, viewport: viewport)), .reachedLimit)
        let result = stitcher.makeImage()!
        XCTAssertEqual(result.height, 230)
        XCTAssertEqual(rows(of: result), Array(page[0..<230]))
    }

    func testWithoutScrollingResultIsFirstFrame() {
        let page = pageRows(200)
        let first = frame(page: page, position: 0, viewport: 100)
        let stitcher = ScrollStitcher(firstFrame: first, maxHeight: 10_000)!
        XCTAssertFalse(stitcher.hasScrolled)
        XCTAssertEqual(rows(of: stitcher.makeImage()!), Array(page[0..<100]))
    }

    func testLimitOptions() {
        XCTAssertEqual(ScrollCaptureLimit.sanitized(12_345), ScrollCaptureLimit.defaultPixels)
        XCTAssertEqual(ScrollCaptureLimit.sanitized(40_000), 40_000)
    }

    // MARK: - Real-world frames

    /// Adds ±1 noise to every channel, like dithering or colour conversion does to a real capture:
    /// the same content is no longer bit-identical from one frame to the next.
    private func noisy(_ rows: [[UInt32]], seed: UInt32) -> [[UInt32]] {
        var state = seed
        func jitter(_ channel: UInt32) -> UInt32 {
            state = state &* 1_664_525 &+ 1_013_904_223
            let delta = Int((state >> 16) % 3) - 1
            return UInt32(min(max(Int(channel) + delta, 0), 255))
        }
        return rows.map { row in
            row.map { pixel in
                0xFF00_0000 | jitter((pixel >> 16) & 0xFF) << 16 | jitter((pixel >> 8) & 0xFF) << 8 | jitter(pixel & 0xFF)
            }
        }
    }

    func testStitchesFramesThatAreNotBitIdentical() {
        let page = pageRows(500)
        let viewport = 120
        let positions = [0, 50, 113, 170, 240, 300, 350, 380]
        let frames = positions.enumerated().map { index, position in
            image(noisy(Array(page[position..<(position + viewport)]), seed: UInt32(index + 1)))
        }
        var stitcher = ScrollStitcher(firstFrame: frames[0], maxHeight: 10_000)!
        XCTAssertEqual(stitcher.add(image(noisy(Array(page[0..<viewport]), seed: 99))), .unchanged)
        for (frame, position) in zip(frames.dropFirst(), positions.dropFirst()) {
            XCTAssertNotEqual(stitcher.add(frame), .lost, "lost at \(position)")
        }
        XCTAssertEqual(stitcher.makeImage()?.height, 380 + viewport)
    }

    func testStaticSidebarInSelectionIsIgnored() {
        // The selection covers a sidebar that stays put beside the content that scrolls.
        let page = pageRows(500)
        let sidebar = pageRows(100, seed: 77).map { Array($0.prefix(12)) }
        let viewport = 100
        func frame(_ position: Int) -> CGImage {
            image((0..<viewport).map { row in sidebar[row] + Array(page[position + row].prefix(width - 12)) })
        }
        var stitcher = ScrollStitcher(firstFrame: frame(0), maxHeight: 10_000)!
        for position in [40, 95, 150, 210] {
            XCTAssertNotEqual(stitcher.add(frame(position)), .lost, "lost at \(position)")
        }
        XCTAssertEqual(stitcher.makeImage()?.height, 210 + viewport)
    }

    func testScrollingTheWrongWayIsReported() {
        let page = pageRows(400)
        let viewport = 100
        var stitcher = ScrollStitcher(firstFrame: frame(page: page, position: 150, viewport: viewport), maxHeight: 10_000)!
        XCTAssertEqual(stitcher.add(frame(page: page, position: 90, viewport: viewport)), .reversed)
        XCTAssertFalse(stitcher.hasScrolled)
        XCTAssertEqual(stitcher.add(frame(page: page, position: 200, viewport: viewport)), .appended(rows: 50))
    }

    func testChangingHeaderAndAnimationDoNotStopStitching() {
        // A translucent header looks different in every frame, and so does a video beside the text.
        let page = pageRows(600)
        let viewport = 100, header = 15
        func frame(_ position: Int) -> CGImage {
            var rows = Array(page[position..<(position + viewport)])
            rows.replaceSubrange(0..<header, with: pageRows(header, seed: UInt32(position + 1_000)))
            let video = pageRows(40, seed: UInt32(position + 5_000))
            for row in 0..<40 { rows[40 + row].replaceSubrange(0..<12, with: video[row].prefix(12)) }
            return image(rows)
        }
        var stitcher = ScrollStitcher(firstFrame: frame(0), maxHeight: 10_000)!
        for position in stride(from: 50, through: 500, by: 50) {
            XCTAssertEqual(stitcher.add(frame(position), expectedOffset: 50), .appended(rows: 50), "at \(position)")
        }
        let result = rows(of: stitcher.makeImage()!)
        XCTAssertEqual(result.count, 600)
        // Right of the video, everything below the first header is the page itself.
        XCTAssertEqual(result[header...].map { Array($0[12...]) }, page[header...].map { Array($0[12...]) })
    }
}
