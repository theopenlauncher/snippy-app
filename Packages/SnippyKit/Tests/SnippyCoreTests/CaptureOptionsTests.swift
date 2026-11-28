// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import XCTest
@testable import SnippyCore

final class CaptureOptionsTests: XCTestCase {

    func testPointerModes() {
        XCTAssertTrue(PointerMode.always.includesPointer(delayed: false))
        XCTAssertTrue(PointerMode.always.includesPointer(delayed: true))
        XCTAssertFalse(PointerMode.never.includesPointer(delayed: false))
        XCTAssertFalse(PointerMode.never.includesPointer(delayed: true))
        XCTAssertFalse(PointerMode.automatic.includesPointer(delayed: false))
        XCTAssertTrue(PointerMode.automatic.includesPointer(delayed: true))
    }

    func testWindowBackgroundFlags() {
        XCTAssertFalse(WindowBackground.trimShadow.keepsShadow)
        XCTAssertTrue(WindowBackground.transparent.keepsShadow)
        XCTAssertTrue(WindowBackground.wallpaper.addsBackdrop)
        XCTAssertTrue(WindowBackground.solidColor.addsBackdrop)
        XCTAssertFalse(WindowBackground.transparent.addsBackdrop)
        XCTAssertFalse(WindowBackground.trimShadow.addsBackdrop)
    }

    func testColorHexRoundTrip() {
        XCTAssertEqual(SRGBColor(hex: "#FF8000"), SRGBColor(red: 1, green: 128.0 / 255, blue: 0))
        XCTAssertEqual(SRGBColor(hex: "00b7c3")?.hex, "#00B7C3")
        XCTAssertNil(SRGBColor(hex: "#12345"))
        XCTAssertNil(SRGBColor(hex: "zzzzzz"))
    }

    func testDelayAndThumbnailOptionsSanitise() {
        XCTAssertEqual(CaptureDelay.sanitized(3), 3)
        XCTAssertEqual(CaptureDelay.sanitized(7), CaptureDelay.defaultSeconds)
        XCTAssertEqual(ThumbnailAutoHide.sanitized(0), 0)
        XCTAssertEqual(ThumbnailAutoHide.sanitized(-4), ThumbnailAutoHide.defaultSeconds)
        XCTAssertEqual(ThumbnailAutoHide.title(0), "Never")
        XCTAssertEqual(ThumbnailAutoHide.title(5), "After 5 seconds")
    }

    // MARK: - Window backgrounds

    private func window(width: Int = 100, height: Int = 60) throws -> CGImage {
        // A white square in the middle of transparent "shadow" pixels.
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = try XCTUnwrap(RegionCompositor.makeContext(width: width, height: height, colorSpace: space))
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 20, y: 20, width: width - 40, height: height - 40))
        return try XCTUnwrap(context.makeImage())
    }

    func testTransparentAndTrimLeaveTheWindowAlone() throws {
        let image = try window()
        for background in [WindowBackground.transparent, .trimShadow] {
            let result = WindowBackgroundComposer.compose(window: image, background: background, scale: 2,
                                                          color: SRGBColor(red: 1, green: 0, blue: 0), wallpaper: nil)
            XCTAssertTrue(result === image, "\(background) should return the captured image untouched")
        }
    }

    func testSolidColourAddsMarginAndFillsTransparency() throws {
        let image = try window()
        let result = WindowBackgroundComposer.compose(window: image, background: .solidColor, scale: 2,
                                                      color: SRGBColor(red: 1, green: 0, blue: 0), wallpaper: nil)
        let margin = Int(WindowBackgroundComposer.marginPoints * 2)
        XCTAssertEqual(result.width, image.width + margin * 2)
        XCTAssertEqual(result.height, image.height + margin * 2)
        let pixels = try rgba(result)
        XCTAssertEqual(pixels.at(0, 0), [255, 0, 0, 255], "margin is the solid colour")
        XCTAssertEqual(pixels.at(margin + 2, margin + 2), [255, 0, 0, 255], "transparent shadow area shows the colour")
        XCTAssertEqual(pixels.at(margin + 50, margin + 30), [255, 255, 255, 255], "the window stays on top")
    }

    func testWallpaperFallsBackToColourWhenMissing() throws {
        let result = WindowBackgroundComposer.compose(window: try window(), background: .wallpaper, scale: 1,
                                                      color: SRGBColor(red: 0, green: 0, blue: 1), wallpaper: nil)
        XCTAssertEqual(try rgba(result).at(1, 1), [0, 0, 255, 255])
    }

    func testWallpaperFillsTheBackdrop() throws {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = try XCTUnwrap(RegionCompositor.makeContext(width: 16, height: 9, colorSpace: space))
        context.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 9))
        let wallpaper = try XCTUnwrap(context.makeImage())
        let result = WindowBackgroundComposer.compose(window: try window(), background: .wallpaper, scale: 1,
                                                      color: SRGBColor(red: 1, green: 0, blue: 0), wallpaper: wallpaper)
        let pixels = try rgba(result)
        XCTAssertEqual(pixels.at(0, 0), [0, 255, 0, 255])
        XCTAssertEqual(pixels.at(result.width - 1, result.height - 1), [0, 255, 0, 255])
    }

    func testAspectFillCoversBounds() {
        let filled = WindowBackgroundComposer.aspectFill(CGSize(width: 16, height: 9),
                                                         in: CGRect(x: 0, y: 0, width: 100, height: 100))
        XCTAssertEqual(filled.height, 100, accuracy: 0.001)
        XCTAssertEqual(filled.width, 100 * 16 / 9, accuracy: 0.001)
        XCTAssertEqual(filled.midX, 50, accuracy: 0.001)
    }
}
