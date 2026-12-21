// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import XCTest
@testable import SnippyCore

final class ColorSamplerTests: XCTestCase {

    /// A 2×2 sRGB image: top row red, green; bottom row blue, transparent.
    private func quadrantImage() -> CGImage {
        // RGBA, premultiplied, rows top to bottom.
        var bytes: [UInt8] = [
            255, 0, 0, 255, 0, 255, 0, 255,
            0, 0, 255, 255, 0, 0, 0, 0,
        ]
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        return bytes.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        }
    }

    func testSamplesFromTheTopLeft() {
        let image = quadrantImage()
        XCTAssertEqual(ColorSampler.color(in: image, x: 0, y: 0), PixelColor(red: 255, green: 0, blue: 0))
        XCTAssertEqual(ColorSampler.color(in: image, x: 1, y: 0), PixelColor(red: 0, green: 255, blue: 0))
        XCTAssertEqual(ColorSampler.color(in: image, x: 0, y: 1), PixelColor(red: 0, green: 0, blue: 255))
    }

    func testTransparentAndOutsideAreNil() {
        let image = quadrantImage()
        XCTAssertNil(ColorSampler.color(in: image, x: 1, y: 1))
        XCTAssertNil(ColorSampler.color(in: image, x: -1, y: 0))
        XCTAssertNil(ColorSampler.color(in: image, x: 2, y: 0))
    }

    func testHex() {
        XCTAssertEqual(PixelColor(red: 0, green: 0, blue: 0).hex, "#000000")
        XCTAssertEqual(PixelColor(red: 255, green: 10, blue: 171).hex, "#FF0AAB")
    }
}
