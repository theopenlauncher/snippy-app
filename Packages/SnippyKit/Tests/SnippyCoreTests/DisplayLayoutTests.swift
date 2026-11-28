// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import XCTest
@testable import SnippyCore

/// Points ↔ pixels across mixed Retina and non-Retina displays.
final class DisplayLayoutTests: XCTestCase {

    // Retina primary (2×) with a 1× monitor to its right, 200 pt higher, and a 1× monitor
    // below-left with negative coordinates.
    let retina = DisplayDescriptor(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), scale: 2)
    let plain = DisplayDescriptor(id: 2, frame: CGRect(x: 1512, y: 200, width: 2560, height: 1440), scale: 1)
    let lowerLeft = DisplayDescriptor(id: 3, frame: CGRect(x: -1920, y: -1080, width: 1920, height: 1080), scale: 1)
    var layout: DisplayLayout { DisplayLayout(displays: [retina, plain, lowerLeft]) }

    // MARK: - Geometry

    func testUnionFrame() {
        XCTAssertEqual(layout.unionFrame, CGRect(x: -1920, y: -1080, width: 1920 + 4072, height: 1080 + 1640))
    }

    func testOutputScaleIsLargestTouched() {
        XCTAssertEqual(layout.outputScale(for: CGRect(x: 10, y: 10, width: 50, height: 50)), 2)
        XCTAssertEqual(layout.outputScale(for: CGRect(x: 2000, y: 1000, width: 50, height: 50)), 1)
        // Straddles the Retina and 1× displays → 2×.
        XCTAssertEqual(layout.outputScale(for: CGRect(x: 1500, y: 500, width: 100, height: 100)), 2)
        // Touches nothing.
        XCTAssertEqual(layout.outputScale(for: CGRect(x: 9000, y: 9000, width: 10, height: 10)), 1)
    }

    func testPixelSizeOfSpanningRegion() {
        XCTAssertTrue(layout.pixelSize(for: CGRect(x: 1500, y: 500, width: 100, height: 100)) == (200, 200))
        XCTAssertTrue(layout.pixelSize(for: CGRect(x: 2000, y: 500, width: 100, height: 100)) == (100, 100))
    }

    func testPiecesOfRegionSpanningMixedDisplays() {
        // 100×100 pt, 12 pt on the Retina display and 88 pt on the 1× one, top at y = 600.
        let rect = CGRect(x: 1500, y: 500, width: 100, height: 100)
        let pieces = layout.pieces(for: rect)
        XCTAssertEqual(pieces.count, 2)

        let left = try! XCTUnwrap(pieces.first { $0.display.id == 1 })
        // Retina source: x 1500 pt → 3000 px; top 600 pt is 382 pt below the top (982) → 764 px.
        XCTAssertEqual(left.sourcePixels, CGRect(x: 3000, y: 764, width: 24, height: 200))
        XCTAssertEqual(left.destinationPixels, CGRect(x: 0, y: 0, width: 24, height: 200))

        let right = try! XCTUnwrap(pieces.first { $0.display.id == 2 })
        // 1× source: x 0; top 600 pt is 1040 pt below the top (1640).
        XCTAssertEqual(right.sourcePixels, CGRect(x: 0, y: 1040, width: 88, height: 100))
        // Enlarged 2× in the output.
        XCTAssertEqual(right.destinationPixels, CGRect(x: 24, y: 0, width: 176, height: 200))
    }

    func testRegionPartlyOffScreenOnlyCoversDisplays() {
        // Hangs off the bottom of the Retina display.
        let pieces = layout.pieces(for: CGRect(x: 100, y: -50, width: 100, height: 100))
        XCTAssertEqual(pieces.count, 1)
        XCTAssertEqual(pieces[0].sourcePixels, CGRect(x: 200, y: 1864, width: 200, height: 100))
        XCTAssertEqual(pieces[0].destinationPixels, CGRect(x: 0, y: 0, width: 200, height: 100))
    }

    func testDominantDisplay() {
        XCTAssertEqual(layout.dominantDisplay(for: CGRect(x: 1500, y: 500, width: 100, height: 100))?.id, 2)
        XCTAssertEqual(layout.dominantDisplay(for: CGRect(x: 1400, y: 500, width: 150, height: 100))?.id, 1)
        XCTAssertNil(layout.dominantDisplay(for: CGRect(x: 9000, y: 0, width: 1, height: 1)))
    }

    func testImagePixelRoundTripOnEachDisplay() {
        for (display, point) in [(retina, CGPoint(x: 10.5, y: 900)),
                                 (plain, CGPoint(x: 2000, y: 1500)),
                                 (lowerLeft, CGPoint(x: -100, y: -1000))] {
            let pixel = DisplayLayout.imagePixel(forGlobal: point, on: display)
            XCTAssertEqual(DisplayLayout.globalPoint(forImagePixel: pixel, on: display), point)
        }
        // Top-left of the Retina display is pixel (0, 0); 1 pt in is 2 px.
        XCTAssertEqual(DisplayLayout.imagePixel(forGlobal: CGPoint(x: 1, y: 981), on: retina), CGPoint(x: 2, y: 2))
        // Bottom-left corner of the lower-left display.
        XCTAssertEqual(DisplayLayout.imagePixel(forGlobal: CGPoint(x: -1920, y: -1080), on: lowerLeft), CGPoint(x: 0, y: 1080))
    }

    // MARK: - Compositing

    func testCropOnSingleDisplayIsExact() throws {
        let images: [UInt32: CGImage] = [1: try solid(width: 3024, height: 1964, rgb: (255, 0, 0))]
        let result = try XCTUnwrap(RegionCompositor.compose(rect: CGRect(x: 10, y: 10, width: 50, height: 25),
                                                            layout: layout, images: images))
        XCTAssertEqual(result.scale, 2)
        XCTAssertEqual(result.image.width, 100)
        XCTAssertEqual(result.image.height, 50)
    }

    func testComposeAcrossMixedDisplaysPlacesEachPiece() throws {
        let images: [UInt32: CGImage] = [
            1: try solid(width: 3024, height: 1964, rgb: (255, 0, 0)),   // Retina = red
            2: try solid(width: 2560, height: 1440, rgb: (0, 0, 255)),   // 1× = blue
        ]
        let rect = CGRect(x: 1500, y: 500, width: 100, height: 100)
        let result = try XCTUnwrap(RegionCompositor.compose(rect: rect, layout: layout, images: images))
        XCTAssertEqual(result.scale, 2)
        XCTAssertEqual(result.image.width, 200)
        XCTAssertEqual(result.image.height, 200)
        let pixels = try rgba(result.image)
        XCTAssertEqual(pixels.at(10, 100), [255, 0, 0, 255], "left 24 px come from the Retina display")
        XCTAssertEqual(pixels.at(23, 100), [255, 0, 0, 255])
        XCTAssertEqual(pixels.at(24, 100), [0, 0, 255, 255], "the rest comes from the 1× display, enlarged")
        XCTAssertEqual(pixels.at(199, 199), [0, 0, 255, 255])
    }

    func testComposeLeavesGapsTransparent() throws {
        // The external display starts 200 pt higher than the primary's bottom, so the region
        // below it (right of the primary) isn't covered by any display.
        let images: [UInt32: CGImage] = [
            1: try solid(width: 3024, height: 1964, rgb: (255, 0, 0)),
            2: try solid(width: 2560, height: 1440, rgb: (0, 0, 255)),
        ]
        let rect = CGRect(x: 1412, y: 100, width: 200, height: 200) // y 100…300; external begins at 200
        let result = try XCTUnwrap(RegionCompositor.compose(rect: rect, layout: layout, images: images))
        let pixels = try rgba(result.image)
        XCTAssertEqual(pixels.at(300, 10), [0, 0, 255, 255], "top-right is on the external display")
        XCTAssertEqual(pixels.at(300, 390)[3], 0, "bottom-right is off every display → transparent")
        XCTAssertEqual(pixels.at(10, 390), [255, 0, 0, 255], "bottom-left is on the primary")
    }

    func testComposeAllDisplaysUsesUnionAndMaxScale() throws {
        let images: [UInt32: CGImage] = [
            1: try solid(width: 3024, height: 1964, rgb: (255, 0, 0)),
            2: try solid(width: 2560, height: 1440, rgb: (0, 0, 255)),
            3: try solid(width: 1920, height: 1080, rgb: (0, 255, 0)),
        ]
        let union = layout.unionFrame
        let result = try XCTUnwrap(RegionCompositor.compose(rect: union, layout: layout, images: images))
        XCTAssertEqual(result.scale, 2)
        XCTAssertEqual(result.image.width, Int(union.width * 2))
        XCTAssertEqual(result.image.height, Int(union.height * 2))
    }

    func testComposeWithoutDisplaysReturnsNil() {
        XCTAssertNil(RegionCompositor.compose(rect: CGRect(x: 9000, y: 9000, width: 10, height: 10),
                                              layout: layout, images: [:]))
    }

    // MARK: - Helpers

    private func solid(width: Int, height: Int, rgb: (UInt8, UInt8, UInt8)) throws -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = try XCTUnwrap(RegionCompositor.makeContext(width: width, height: height, colorSpace: space))
        context.setFillColor(CGColor(srgbRed: CGFloat(rgb.0) / 255, green: CGFloat(rgb.1) / 255,
                                     blue: CGFloat(rgb.2) / 255, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }
}

/// Reads an image as RGBA bytes (top-left origin).
struct RGBAPixels {
    let width: Int
    let bytes: [UInt8]

    func at(_ x: Int, _ y: Int) -> [UInt8] {
        let offset = (y * width + x) * 4
        return Array(bytes[offset..<offset + 4])
    }
}

func rgba(_ image: CGImage) throws -> RGBAPixels {
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
        guard let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                                      bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return true
    }
    guard drawn else { throw XCTSkip("Couldn't create a bitmap context") }
    return RGBAPixels(width: image.width, bytes: bytes)
}
