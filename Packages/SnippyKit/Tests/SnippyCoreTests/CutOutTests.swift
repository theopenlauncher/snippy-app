// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import XCTest
@testable import SnippyCore

final class CutOutTests: XCTestCase {

    // MARK: - Fixtures

    /// An opaque image whose row `r` is filled with the value `0xFF000000 | (r + 1)`, so every
    /// output pixel tells which source row it came from (0 = transparent).
    private func rowImage(width: Int, height: Int) -> CGImage {
        var pixels = (0..<height).flatMap { row in [UInt32](repeating: 0xFF00_0000 | UInt32(row + 1), count: width) }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        return pixels.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                      bytesPerRow: width * 4, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
                .makeImage()!
        }
    }

    /// Source row per pixel (`nil` where transparent), indexed `[row][column]`.
    private func sourceRows(of image: CGImage) -> [[Int?]] {
        let context = RegionCompositor.makeContext(width: image.width, height: image.height,
                                                   colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let stride = context.bytesPerRow / 4
        let pixels = context.data!.bindMemory(to: UInt32.self, capacity: stride * image.height)
        return (0..<image.height).map { row in
            (0..<image.width).map { column in
                let value = pixels[row * stride + column]
                return value >> 24 == 0 ? nil : Int(value & 0x00FF_FFFF) - 1
            }
        }
    }

    private func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> [CGPoint] {
        [CGPoint(x: x, y: y), CGPoint(x: x + width, y: y),
         CGPoint(x: x + width, y: y + height), CGPoint(x: x, y: y + height)]
    }

    // MARK: - Band

    func testRectangleBandSpansFullWidth() {
        // Only the middle columns are selected; the band still covers every column.
        let band = CutOut.band(removing: rect(3, 4, 2, 3), columns: 8, height: 10)!
        XCTAssertEqual(band.upper, Array(repeating: 4, count: 8))
        XCTAssertEqual(band.lower, Array(repeating: 7, count: 8))
    }

    func testFractionalEdgesRemoveEveryTouchedRow() {
        let band = CutOut.band(removing: rect(0, 2.4, 4, 2.2), columns: 4, height: 10)!
        XCTAssertEqual(band.upper.first, 2)
        XCTAssertEqual(band.lower.first, 5)
    }

    func testSlantedShapeFollowsEdgesAndExtendsEnds() {
        // A parallelogram dropping 1 row per column between x = 2 and x = 6.
        let shape = [CGPoint(x: 2, y: 2), CGPoint(x: 6, y: 6), CGPoint(x: 6, y: 8), CGPoint(x: 2, y: 4)]
        let band = CutOut.band(removing: shape, columns: 8, height: 12)!
        XCTAssertEqual(band.upper, [2, 2, 2, 3, 4, 5, 5, 5])
        XCTAssertEqual(band.lower, [5, 5, 5, 6, 7, 8, 8, 8])
    }

    func testBandIsClampedToTheImage() {
        let band = CutOut.band(removing: rect(-5, -3, 20, 5), columns: 4, height: 6)!
        XCTAssertEqual(band.upper, [0, 0, 0, 0])
        XCTAssertEqual(band.lower, [2, 2, 2, 2])
    }

    func testEmptySelectionsRemoveNothing() {
        XCTAssertNil(CutOut.band(removing: rect(1, 3, 4, 0), columns: 8, height: 8)) // no height
        XCTAssertNil(CutOut.band(removing: rect(20, 1, 4, 4), columns: 8, height: 8)) // off the image
        XCTAssertNil(CutOut.band(removing: [CGPoint(x: 1, y: 1)], columns: 8, height: 8))
    }

    // MARK: - Split and join

    func testStraightCutJoinsTopAndBottom() {
        let image = rowImage(width: 4, height: 10)
        let split = CutOut.split(image, removing: rect(0, 3, 4, 4))! // removes rows 3..<7
        XCTAssertTrue(split.hasTwoPieces)
        XCTAssertEqual(split.top?.height, 3)
        XCTAssertEqual(split.bottom?.height, 3)
        XCTAssertEqual(split.bottomRestingY, 3)
        XCTAssertEqual(split.height(gap: 0), 6)

        let joined = split.joined(gap: 0)!
        XCTAssertEqual(joined.width, 4)
        XCTAssertEqual(sourceRows(of: joined).map { $0[0] }, [0, 1, 2, 7, 8, 9])
    }

    func testGapAddsTransparentRows() {
        let image = rowImage(width: 3, height: 8)
        let split = CutOut.split(image, removing: rect(0, 2, 3, 2))!
        let joined = split.joined(gap: 2)!
        XCTAssertEqual(joined.height, 8)
        XCTAssertEqual(sourceRows(of: joined).map { $0[1] }, [0, 1, nil, nil, 4, 5, 6, 7])
    }

    func testCurvedCutNestsThePiecesAndLeavesTransparentGaps() {
        let image = rowImage(width: 8, height: 12)
        // Removes 3 rows per column, sloping down from column 2 to column 6.
        let shape = [CGPoint(x: 2, y: 2), CGPoint(x: 6, y: 6), CGPoint(x: 6, y: 9), CGPoint(x: 2, y: 5)]
        let split = CutOut.split(image, removing: shape)!
        let rows = sourceRows(of: split.joined(gap: 0)!)
        // Sampled at column centres the slanted edges fall mid-row, so each column loses 4 whole rows.
        XCTAssertEqual(rows.count, 12 - 4)
        // Every column keeps its own rows above the band, then continues straight after it.
        for column in 0..<8 {
            let kept = rows.map { $0[column] }.compactMap { $0 }
            let band = CutOut.band(removing: shape, columns: 8, height: 12)!
            let expected = Array(0..<band.upper[column]) + Array(band.lower[column]..<12)
            XCTAssertEqual(kept, expected, "column \(column)")
        }
        XCTAssertFalse(rows.contains { $0.contains(nil) }, "an equal-height band closes up completely")
    }

    func testUnevenBandClosesOnlyAsFarAsTheNarrowestColumn() {
        let image = rowImage(width: 4, height: 10)
        // Removes 2 rows on the left half, 4 rows on the right half.
        let shape = [CGPoint(x: 0, y: 3), CGPoint(x: 4, y: 3), CGPoint(x: 4, y: 7), CGPoint(x: 2, y: 7),
                     CGPoint(x: 2, y: 5), CGPoint(x: 0, y: 5)]
        let split = CutOut.split(image, removing: shape)!
        XCTAssertEqual(split.height(gap: 0), 8)
        let rows = sourceRows(of: split.joined(gap: 0)!)
        XCTAssertEqual(rows.map { $0[0] }, [0, 1, 2, 5, 6, 7, 8, 9])
        XCTAssertEqual(rows.map { $0[3] }, [0, 1, 2, nil, nil, 7, 8, 9])
    }

    func testCutFromTheTopEdgeLeavesOnlyTheBottom() {
        let image = rowImage(width: 3, height: 6)
        let split = CutOut.split(image, removing: rect(0, -2, 3, 4))!
        XCTAssertNil(split.top)
        XCTAssertFalse(split.hasTwoPieces)
        XCTAssertEqual(sourceRows(of: split.joined(gap: 0)!).map { $0[0] }, [2, 3, 4, 5])
    }

    func testRemovingEverythingFails() {
        XCTAssertNil(CutOut.split(rowImage(width: 3, height: 4), removing: rect(-1, -1, 5, 6)))
    }
}
