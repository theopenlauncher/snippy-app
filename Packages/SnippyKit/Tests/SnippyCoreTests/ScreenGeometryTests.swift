// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import XCTest
@testable import SnippyCore

final class ScreenGeometryTests: XCTestCase {

    // Primary: 1512×982 Retina laptop. External: 2560×1440 @1× placed to the right and 200 pt higher.
    // A third display sits *below-left* of the primary (negative coordinates).
    let primary = DisplayDescriptor(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), scale: 2)
    let external = DisplayDescriptor(id: 2, frame: CGRect(x: 1512, y: 200, width: 2560, height: 1440), scale: 1)
    let lowerLeft = DisplayDescriptor(id: 3, frame: CGRect(x: -1920, y: -1080, width: 1920, height: 1080), scale: 1)
    var displays: [DisplayDescriptor] { [external, primary, lowerLeft] }

    func testFlipIsItsOwnInverse() {
        let rect = CGRect(x: 10, y: 20, width: 300, height: 400)
        let flipped = ScreenGeometry.flip(rect, primaryDisplayHeight: 982)
        XCTAssertEqual(flipped, CGRect(x: 10, y: 982 - 420, width: 300, height: 400))
        XCTAssertEqual(ScreenGeometry.flip(flipped, primaryDisplayHeight: 982), rect)
    }

    func testFlipPoint() {
        XCTAssertEqual(ScreenGeometry.flip(CGPoint(x: 5, y: 0), primaryDisplayHeight: 982), CGPoint(x: 5, y: 982))
    }

    func testExternalDisplayAboveInQuartzSpaceHasNegativeY() {
        // External's top edge (Cocoa y = 1640) is above the primary's top (982) → negative Quartz y.
        let quartz = ScreenGeometry.flip(external.frame, primaryDisplayHeight: 982)
        XCTAssertEqual(quartz.minY, 982 - 1640)
    }

    func testPrimaryHeightFindsDisplayAtOrigin() {
        XCTAssertEqual(ScreenGeometry.primaryDisplayHeight(in: displays), 982)
        XCTAssertEqual(ScreenGeometry.primaryDisplayHeight(in: []), 0)
    }

    func testDisplayContainingPoint() {
        XCTAssertEqual(ScreenGeometry.display(containing: CGPoint(x: 100, y: 100), in: displays)?.id, 1)
        XCTAssertEqual(ScreenGeometry.display(containing: CGPoint(x: 2000, y: 1000), in: displays)?.id, 2)
        XCTAssertEqual(ScreenGeometry.display(containing: CGPoint(x: -10, y: -10), in: displays)?.id, 3)
    }

    func testSharedEdgeBelongsToExactlyOneDisplay() {
        // x = 1512 is the primary's max edge and the external's min edge.
        XCTAssertEqual(ScreenGeometry.display(containing: CGPoint(x: 1512, y: 500), in: displays)?.id, 2)
        XCTAssertEqual(ScreenGeometry.display(containing: CGPoint(x: 1511.9, y: 500), in: displays)?.id, 1)
    }

    func testPointOutsideAllDisplaysFallsBackToNearest() {
        XCTAssertEqual(ScreenGeometry.display(containing: CGPoint(x: 700, y: 5000), in: displays)?.id, 2)
        XCTAssertEqual(ScreenGeometry.display(containing: CGPoint(x: 700, y: -500), in: displays)?.id, 1)
    }

    func testPixelSizeRounds() {
        XCTAssertTrue(ScreenGeometry.pixelSize(of: CGSize(width: 1512, height: 982), scale: 2) == (3024, 1964))
        XCTAssertTrue(ScreenGeometry.pixelSize(of: CGSize(width: 100.4, height: 0.6), scale: 1) == (100, 1))
    }

    func testPixelRectOnRetinaDisplayFlipsAndScales() {
        // 100×50 pt rect whose top-left is 10 pt from the left and 20 pt from the top.
        let rect = CGRect(x: 10, y: 982 - 20 - 50, width: 100, height: 50)
        XCTAssertEqual(ScreenGeometry.pixelRect(forGlobalRect: rect, on: primary),
                       CGRect(x: 20, y: 40, width: 200, height: 100))
    }

    func testPixelRectOnOffsetNonRetinaDisplay() {
        // Top-left corner of the external display.
        let rect = CGRect(x: 1512, y: 1640 - 10, width: 30, height: 10)
        XCTAssertEqual(ScreenGeometry.pixelRect(forGlobalRect: rect, on: external),
                       CGRect(x: 0, y: 0, width: 30, height: 10))
    }

    func testPixelRectIsClippedToDisplay() {
        let rect = CGRect(x: 1500, y: 900, width: 100, height: 200)
        XCTAssertEqual(ScreenGeometry.pixelRect(forGlobalRect: rect, on: primary),
                       CGRect(x: 3000, y: 0, width: 24, height: 164))
    }

    func testPixelRectOutsideDisplayIsNil() {
        XCTAssertNil(ScreenGeometry.pixelRect(forGlobalRect: CGRect(x: 5000, y: 0, width: 10, height: 10), on: primary))
    }

    func testFractionalRectSnapsOutward() {
        XCTAssertEqual(ScreenGeometry.snapOutward(CGRect(x: 0.5, y: 1.25, width: 10, height: 10)),
                       CGRect(x: 0, y: 1, width: 11, height: 11))
        // Floating-point noise must not add a pixel.
        XCTAssertEqual(ScreenGeometry.snapOutward(CGRect(x: 0, y: 0, width: 99.9999999, height: 100.0000001)),
                       CGRect(x: 0, y: 0, width: 100, height: 100))
    }

    func testDisplayPixelSize() {
        XCTAssertTrue(primary.pixelSize == (3024, 1964))
        XCTAssertTrue(external.pixelSize == (2560, 1440))
    }
}
