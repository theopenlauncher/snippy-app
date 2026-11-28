// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import XCTest
@testable import SnippyCore

final class SelectionTests: XCTestCase {

    let retina = DisplayDescriptor(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), scale: 2)
    let plain = DisplayDescriptor(id: 2, frame: CGRect(x: 1512, y: 200, width: 2560, height: 1440), scale: 1)

    // MARK: - Rectangle and square constraint

    func testRectNormalisesAnyDragDirection() {
        let anchor = CGPoint(x: 100, y: 100)
        XCTAssertEqual(SelectionMath.rect(from: anchor, to: CGPoint(x: 150, y: 130), square: false),
                       CGRect(x: 100, y: 100, width: 50, height: 30))
        XCTAssertEqual(SelectionMath.rect(from: anchor, to: CGPoint(x: 40, y: 20), square: false),
                       CGRect(x: 40, y: 20, width: 60, height: 80))
    }

    func testSquareUsesLargerSideInEveryQuadrant() {
        let anchor = CGPoint(x: 100, y: 100)
        // Up-right: dx 50, dy 20 → 50×50 growing right and up.
        XCTAssertEqual(SelectionMath.rect(from: anchor, to: CGPoint(x: 150, y: 120), square: true),
                       CGRect(x: 100, y: 100, width: 50, height: 50))
        // Down-left: dx −10, dy −40 → 40×40 growing left and down.
        XCTAssertEqual(SelectionMath.rect(from: anchor, to: CGPoint(x: 90, y: 60), square: true),
                       CGRect(x: 60, y: 60, width: 40, height: 40))
        // Up-left.
        XCTAssertEqual(SelectionMath.rect(from: anchor, to: CGPoint(x: 70, y: 105), square: true),
                       CGRect(x: 70, y: 100, width: 30, height: 30))
        // Down-right.
        XCTAssertEqual(SelectionMath.rect(from: anchor, to: CGPoint(x: 105, y: 30), square: true),
                       CGRect(x: 100, y: 30, width: 70, height: 70))
    }

    func testAreaSelectionRect() {
        var selection = AreaSelection(current: CGPoint(x: 5, y: 5))
        XCTAssertNil(selection.rect)
        XCTAssertFalse(selection.isDragging)
        selection.anchor = CGPoint(x: 0, y: 0)
        selection.current = CGPoint(x: 30, y: 10)
        XCTAssertEqual(selection.rect, CGRect(x: 0, y: 0, width: 30, height: 10))
        selection.constrainSquare = true
        XCTAssertEqual(selection.rect, CGRect(x: 0, y: 0, width: 30, height: 30))
    }

    func testTinyDragIsNotUsable() {
        XCTAssertFalse(SelectionMath.isUsable(nil))
        XCTAssertFalse(SelectionMath.isUsable(CGRect(x: 0, y: 0, width: 1, height: 50)))
        XCTAssertTrue(SelectionMath.isUsable(CGRect(x: 0, y: 0, width: 2, height: 2)))
    }

    // MARK: - Pixel grid and nudging

    func testSnapToPixelGridDependsOnScale() {
        XCTAssertEqual(SelectionMath.snapToPixelGrid(CGPoint(x: 10.3, y: 10.8), scale: 1), CGPoint(x: 10, y: 11))
        XCTAssertEqual(SelectionMath.snapToPixelGrid(CGPoint(x: 10.3, y: 10.8), scale: 2), CGPoint(x: 10.5, y: 11))
        // Scale below 1 is treated as 1.
        XCTAssertEqual(SelectionMath.snapToPixelGrid(CGPoint(x: 10.3, y: 0), scale: 0), CGPoint(x: 10, y: 0))
    }

    func testNudgeMovesByOnePhysicalPixel() {
        XCTAssertEqual(SelectionMath.nudge(CGPoint(x: 10, y: 10), dx: 1, dy: 0, scale: 1), CGPoint(x: 11, y: 10))
        XCTAssertEqual(SelectionMath.nudge(CGPoint(x: 10, y: 10), dx: 1, dy: -1, scale: 2), CGPoint(x: 10.5, y: 9.5))
        XCTAssertEqual(SelectionMath.nudge(CGPoint(x: 10, y: 10), dx: -10, dy: 0, scale: 2), CGPoint(x: 5, y: 10))
    }

    func testNudgeFirstSnapsOffGridPointsToTheGrid() {
        // 10.3 → 10.5 on a 2× grid, then one pixel right.
        XCTAssertEqual(SelectionMath.nudge(CGPoint(x: 10.3, y: 0), dx: 1, dy: 0, scale: 2), CGPoint(x: 11, y: 0))
    }

    func testClampKeepsPointOnDisplays() {
        let displays = [retina, plain]
        // Inside: unchanged. Far max edges are allowed (a corner may sit on them).
        XCTAssertEqual(SelectionMath.clamp(CGPoint(x: 100, y: 100), to: displays), CGPoint(x: 100, y: 100))
        XCTAssertEqual(SelectionMath.clamp(CGPoint(x: 1512, y: 982), to: displays), CGPoint(x: 1512, y: 982))
        // Below the primary → pulled up onto it.
        XCTAssertEqual(SelectionMath.clamp(CGPoint(x: 100, y: -30), to: displays), CGPoint(x: 100, y: 0))
        // In the gap above the primary, left of the external → nearest display edge.
        XCTAssertEqual(SelectionMath.clamp(CGPoint(x: 1500, y: 1200), to: displays), CGPoint(x: 1512, y: 1200))
    }

    func testPrecisionMoveSlowsMovement() {
        XCTAssertEqual(SelectionMath.precisionMove(CGPoint(x: 0, y: 0), delta: CGVector(dx: 8, dy: -4)),
                       CGPoint(x: 2, y: -1))
        XCTAssertEqual(SelectionMath.precisionMove(CGPoint(x: 0, y: 0), delta: CGVector(dx: 10, dy: 0), factor: 0.5),
                       CGPoint(x: 5, y: 0))
    }

    // MARK: - Window snapping and picking

    let windowA = CGRect(x: 100, y: 100, width: 400, height: 300)   // edges x 100/500, y 100/400
    let windowB = CGRect(x: 600, y: 100, width: 200, height: 200)

    func testSnapsToNearbyWindowEdge() {
        XCTAssertEqual(SelectionMath.snap(CGPoint(x: 105, y: 250), toEdgesOf: [windowA]), CGPoint(x: 100, y: 250))
        XCTAssertEqual(SelectionMath.snap(CGPoint(x: 300, y: 396), toEdgesOf: [windowA]), CGPoint(x: 300, y: 400))
        // Both axes at a corner.
        XCTAssertEqual(SelectionMath.snap(CGPoint(x: 497, y: 104), toEdgesOf: [windowA]), CGPoint(x: 500, y: 100))
    }

    func testDoesNotSnapBeyondThreshold() {
        XCTAssertEqual(SelectionMath.snap(CGPoint(x: 120, y: 250), toEdgesOf: [windowA]), CGPoint(x: 120, y: 250))
        XCTAssertEqual(SelectionMath.snap(CGPoint(x: 112, y: 250), toEdgesOf: [windowA], threshold: 8),
                       CGPoint(x: 112, y: 250))
        XCTAssertEqual(SelectionMath.snap(CGPoint(x: 112, y: 250), toEdgesOf: [windowA], threshold: 12),
                       CGPoint(x: 100, y: 250))
    }

    func testDoesNotSnapToEdgeThePointIsNotLevelWith() {
        // x = 103 is near windowA's left edge, but y = 900 is far above the window.
        XCTAssertEqual(SelectionMath.snap(CGPoint(x: 103, y: 900), toEdgesOf: [windowA]), CGPoint(x: 103, y: 900))
    }

    func testSnapsToTheClosestOfSeveralEdges() {
        // Between windowA's right edge (500) and windowB's left edge (600) → 594 is 6 from B.
        XCTAssertEqual(SelectionMath.snap(CGPoint(x: 594, y: 150), toEdgesOf: [windowA, windowB]), CGPoint(x: 600, y: 150))
        XCTAssertEqual(SelectionMath.snap(CGPoint(x: 503, y: 150), toEdgesOf: [windowA, windowB]), CGPoint(x: 500, y: 150))
    }

    func testNoWindowsMeansNoSnap() {
        XCTAssertEqual(SelectionMath.snap(CGPoint(x: 3, y: 4), toEdgesOf: []), CGPoint(x: 3, y: 4))
    }

    func testWindowPickingChoosesFrontMost() {
        let front = WindowInfo(id: 1, frame: CGRect(x: 0, y: 0, width: 100, height: 100), ownerPID: 10, ownerName: "Front")
        let back = WindowInfo(id: 2, frame: CGRect(x: 50, y: 50, width: 200, height: 200), ownerPID: 11, ownerName: "Back")
        let windows = [front, back] // front to back
        XCTAssertEqual(SelectionMath.window(at: CGPoint(x: 75, y: 75), in: windows)?.id, 1)
        XCTAssertEqual(SelectionMath.window(at: CGPoint(x: 150, y: 150), in: windows)?.id, 2)
        XCTAssertNil(SelectionMath.window(at: CGPoint(x: 400, y: 400), in: windows))
    }

    func testWindowDisplayName() {
        XCTAssertEqual(WindowInfo(id: 1, frame: .zero, ownerPID: 1, ownerName: "Safari", title: "Docs").displayName, "Safari — Docs")
        XCTAssertEqual(WindowInfo(id: 1, frame: .zero, ownerPID: 1, ownerName: "Finder").displayName, "Finder")
        XCTAssertEqual(WindowInfo(id: 1, frame: .zero, ownerPID: 1).displayName, "Window")
    }

    // MARK: - Repeat area storage

    func testRectCodecRoundTrip() {
        let rect = CGRect(x: -1920.5, y: 200, width: 640, height: 480.5)
        XCTAssertEqual(RectCodec.decode(RectCodec.encode(rect)), rect)
    }

    func testRectCodecRejectsGarbage() {
        XCTAssertNil(RectCodec.decode(nil))
        XCTAssertNil(RectCodec.decode(""))
        XCTAssertNil(RectCodec.decode("1,2,3"))
        XCTAssertNil(RectCodec.decode("1,2,0,10"))
        XCTAssertNil(RectCodec.decode("a,b,c,d"))
    }
}
