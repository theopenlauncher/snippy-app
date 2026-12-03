// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import CoreImage
import CoreText
import XCTest
@testable import SnippyCore

final class TextRecognitionTests: XCTestCase {

    func testDecodesQRCode() throws {
        let url = "https://example.com/snippy?q=1"
        let result = try TextRecognizer.recognize(in: try qrImage(url))
        XCTAssertEqual(result, .codes([url]))
        XCTAssertEqual(result.clipboardString, url)
    }

    func testRecognisesText() throws {
        let result = try TextRecognizer.recognize(in: textImage(["Hello Snippy", "Second line here"]))
        guard case .text(let text) = result else { return XCTFail("Expected text, got \(result)") }
        let lines = text.components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines.first?.lowercased(), "hello snippy")
        XCTAssertEqual(lines.last?.lowercased(), "second line here")
    }

    func testBlankImageFindsNothing() throws {
        XCTAssertEqual(try TextRecognizer.recognize(in: textImage([])), .nothing)
        XCTAssertNil(RecognitionResult.nothing.clipboardString)
    }

    func testWarmUpMakesFirstRecognitionFast() throws {
        let start = Date()
        TextRecognizer.warmUp()
        let warmUp = Date().timeIntervalSince(start)
        let afterStart = Date()
        _ = try TextRecognizer.recognize(in: textImage(["Warm model"]))
        let recognition = Date().timeIntervalSince(afterStart)
        print("Text model warm-up: \(String(format: "%.2f", warmUp)) s, then recognition: \(String(format: "%.2f", recognition)) s")
        XCTAssertLessThan(recognition, 5, "Recognition after warm-up should not be loading models")
    }

    func testJoiningLines() {
        XCTAssertEqual(TextRecognizer.joiningLines("Main window\nZoom with\n\n  mouse wheel "),
                       "Main window Zoom with mouse wheel")
        XCTAssertEqual(TextRecognizer.joiningLines("well-\nknown"), "well-known")
        XCTAssertEqual(TextRecognizer.joiningLines(""), "")
    }

    // MARK: - Fixtures

    private func qrImage(_ payload: String) throws -> CGImage {
        let filter = try XCTUnwrap(CIFilter(name: "CIQRCodeGenerator"))
        filter.setValue(Data(payload.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        let output = try XCTUnwrap(filter.outputImage).transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        // A quiet zone around the code, like on screen.
        let padded = output.transformed(by: CGAffineTransform(translationX: 40, y: 40))
            .composited(over: CIImage(color: .white).cropped(to: output.extent.insetBy(dx: -40, dy: -40)
                .offsetBy(dx: 40, dy: 40)))
        return try XCTUnwrap(CIContext().createCGImage(padded, from: padded.extent))
    }

    private func textImage(_ lines: [String]) -> CGImage {
        let width = 900, height = 300
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Helvetica" as CFString, 48, nil)
        for (index, line) in lines.enumerated() {
            let attributed = NSAttributedString(string: line, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
            ])
            context.textPosition = CGPoint(x: 40, y: height - 90 - index * 90)
            CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
        }
        return context.makeImage()!
    }
}
