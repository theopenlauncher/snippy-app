// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import ImageIO
import XCTest
@testable import SnippyCore

final class ImageExportTests: XCTestCase {

    /// A width×height image: left half opaque red, right half fully transparent.
    private func makeImage(width: Int = 40, height: Int = 20) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        return context.makeImage()!
    }

    private func decode(_ data: Data) throws -> (image: CGImage, properties: [CFString: Any]) {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        return (image, props)
    }

    /// RGBA of one pixel (x from left, y from top).
    private func pixel(_ image: CGImage, x: Int, y: Int) -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &buffer, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return buffer
    }

    func testPNGRoundTripKeepsSizeAlphaAndDPI() throws {
        let data = try ImageEncoder.encode(makeImage(), as: .png, dpi: 144)
        XCTAssertEqual(Array(data.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        let (image, props) = try decode(data)
        XCTAssertEqual(image.width, 40)
        XCTAssertEqual(image.height, 20)
        XCTAssertEqual((props[kCGImagePropertyDPIWidth] as? Double) ?? 0, 144, accuracy: 1)
        XCTAssertEqual(pixel(image, x: 5, y: 5)[3], 255)
        XCTAssertEqual(pixel(image, x: 35, y: 5)[3], 0)
    }

    func testJPEGFlattensTransparencyOntoWhite() throws {
        let data = try ImageEncoder.encode(makeImage(), as: .jpeg, quality: 1, dpi: 72)
        XCTAssertEqual(Array(data.prefix(2)), [0xFF, 0xD8])
        let (image, _) = try decode(data)
        let right = pixel(image, x: 35, y: 10)
        XCTAssertGreaterThan(right[0], 240)
        XCTAssertGreaterThan(right[1], 240)
        XCTAssertGreaterThan(right[2], 240)
        let left = pixel(image, x: 5, y: 10)
        XCTAssertGreaterThan(left[0], 230)
        XCTAssertLessThan(left[1], 30)
    }

    func testJPEGQualityAffectsSize() throws {
        // A noisy image so compression differences show.
        let width = 64, height = 64
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        var seed: UInt32 = 42
        for i in stride(from: 0, to: bytes.count, by: 4) {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            bytes[i] = UInt8(truncatingIfNeeded: seed >> 8)
            bytes[i + 1] = UInt8(truncatingIfNeeded: seed >> 16)
            bytes[i + 2] = UInt8(truncatingIfNeeded: seed >> 24)
            bytes[i + 3] = 255
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let noisy = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let low = try ImageEncoder.encode(noisy, as: .jpeg, quality: 0.2)
        let high = try ImageEncoder.encode(noisy, as: .jpeg, quality: 1.0)
        XCTAssertLessThan(low.count, high.count)
    }

    func testHEICWhenSupported() throws {
        guard ImageFormat.heic.isSupportedForWriting else {
            XCTAssertThrowsError(try ImageEncoder.encode(makeImage(), as: .heic))
            return
        }
        let (image, _) = try decode(try ImageEncoder.encode(makeImage(), as: .heic))
        XCTAssertEqual(image.width, 40)
    }

    func testScalerHalvesRetinaImage() throws {
        let scaled = try XCTUnwrap(ImageScaler.scaled(makeImage(width: 400, height: 200), by: 0.5))
        XCTAssertEqual(scaled.width, 200)
        XCTAssertEqual(scaled.height, 100)
        XCTAssertNil(ImageScaler.scaled(makeImage(), by: 0))
    }

    func testExportRendererDownscalesOnlyRetina() {
        let retina = CapturedImage(image: makeImage(width: 400, height: 200), scale: 2,
                                   sourceRect: .zero, displayID: 1, kind: .fullscreen)
        XCTAssertEqual(retina.pointSize, CGSize(width: 200, height: 100))
        XCTAssertEqual(retina.dpi, 144)

        let kept = ExportRenderer.prepare(retina, options: ExportOptions(downscaleRetina: false))
        XCTAssertEqual(kept.image.width, 400)
        XCTAssertEqual(kept.dpi, 144)

        let down = ExportRenderer.prepare(retina, options: ExportOptions(downscaleRetina: true))
        XCTAssertEqual(down.image.width, 200)
        XCTAssertEqual(down.dpi, 72)

        let standard = CapturedImage(image: makeImage(), scale: 1, sourceRect: .zero, displayID: 1, kind: .fullscreen)
        XCTAssertEqual(ExportRenderer.prepare(standard, options: ExportOptions(downscaleRetina: true)).image.width, 40)
    }

    func testFormatFromExtension() {
        XCTAssertEqual(ImageFormat(fileExtension: "JPG"), .jpeg)
        XCTAssertEqual(ImageFormat(fileExtension: ".jpeg"), .jpeg)
        XCTAssertEqual(ImageFormat(fileExtension: "png"), .png)
        XCTAssertEqual(ImageFormat(fileExtension: "heif"), .heic)
        XCTAssertNil(ImageFormat(fileExtension: "gif"))
    }

    func testUniqueFileURLAppendsCounter() {
        let folder = URL(fileURLWithPath: "/tmp/snippy-test", isDirectory: true)
        let taken: Set<String> = ["Shot.png", "Shot 2.png"]
        let url = UniqueFileURL.make(in: folder, baseName: "Shot", fileExtension: "png") {
            taken.contains($0.lastPathComponent)
        }
        XCTAssertEqual(url.lastPathComponent, "Shot 3.png")
        XCTAssertEqual(UniqueFileURL.make(in: folder, baseName: "New", fileExtension: "jpg") { _ in false }.lastPathComponent,
                       "New.jpg")
    }
}
