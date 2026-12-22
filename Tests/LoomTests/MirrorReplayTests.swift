import XCTest
@testable import LoomGeometry

final class MirrorReplayTests: XCTestCase {
    func testTranslationRequiresTheSameLinearPart() {
        let old = LoomTransform(a: 1, b: 0, c: 0, d: 1, tx: 10, ty: 20)
        let moved = LoomTransform(a: 1, b: 0, c: 0, d: 1, tx: 4, ty: 26)
        let shift = LoomMirrorReplay.translation(from: old, to: moved)
        XCTAssertEqual(shift?.x, -6)
        XCTAssertEqual(shift?.y, 6)
        XCTAssertNil(LoomMirrorReplay.translation(from: old, to: LoomTransform(a: 2, b: 0, c: 0, d: 1, tx: 4, ty: 26)))
        XCTAssertNil(LoomMirrorReplay.translation(from: old, to: LoomTransform(a: 1, b: 0, c: 0, d: 1, tx: .infinity, ty: 0)))
    }

    func testPixelAlignmentUsesTheDeviceScale() {
        XCTAssertTrue(LoomMirrorReplay.isPixelAligned(CGPoint(x: 1.5, y: -2), scale: 2))
        XCTAssertFalse(LoomMirrorReplay.isPixelAligned(CGPoint(x: 1.25, y: 0), scale: 2))
        XCTAssertTrue(LoomMirrorReplay.isPixelAligned(CGPoint(x: 0, y: 0), scale: 2))
    }

    func testSettledKeepsFullyVisibleAndFullyHiddenExtents() {
        let clip = CGRect(x: 0, y: 0, width: 100, height: 80)
        let inside = CGRect(x: 10, y: 10, width: 20, height: 20)
        let moved = CGRect(x: 12, y: 18, width: 20, height: 20)
        XCTAssertTrue(LoomMirrorReplay.isSettled(extent: inside, clip: clip, moved: moved, nextClip: clip))
        let hidden = CGRect(x: 0, y: 120, width: 20, height: 20)
        let stillHidden = CGRect(x: 0, y: 140, width: 20, height: 20)
        XCTAssertTrue(LoomMirrorReplay.isSettled(extent: hidden, clip: clip, moved: stillHidden, nextClip: clip))
        let crossing = CGRect(x: 10, y: 70, width: 20, height: 20)
        XCTAssertFalse(LoomMirrorReplay.isSettled(extent: inside, clip: clip, moved: crossing, nextClip: clip))
        XCTAssertTrue(LoomMirrorReplay.isSettled(extent: .null, clip: clip, moved: crossing, nextClip: clip))
    }

    func testWrappedRangeDropsTheOuterTranslation() {
        XCTAssertEqual(LoomMirrorReplay.wrapped(4 ..< 10, shift: CGPoint(x: 0, y: 8)), 5 ..< 9)
        XCTAssertEqual(LoomMirrorReplay.wrapped(4 ..< 10, shift: CGPoint(x: 0, y: 0)), 4 ..< 10)
        XCTAssertEqual(LoomMirrorReplay.wrapped(4 ..< 5, shift: CGPoint(x: 1, y: 0)), 4 ..< 5)
        XCTAssertEqual(LoomMirrorReplay.accumulated(CGPoint(x: 2, y: 3), CGPoint(x: 4, y: -1)), CGPoint(x: 6, y: 2))
        XCTAssertEqual(LoomMirrorReplay.moved(CGRect(x: 1, y: 2, width: 3, height: 4), by: CGPoint(x: 5, y: -2)),
                       CGRect(x: 6, y: 0, width: 3, height: 4))
        XCTAssertTrue(LoomMirrorReplay.moved(.null, by: CGPoint(x: 5, y: 1)).isNull)
    }

    func testContainsAndIntersectsRejectNullAndEmptyRects() {
        let clip = CGRect(x: 0, y: 0, width: 40, height: 40)
        XCTAssertTrue(LoomMirrorReplay.contains(clip, CGRect(x: 0, y: 0, width: 40, height: 40)))
        XCTAssertFalse(LoomMirrorReplay.contains(clip, CGRect(x: 0, y: 0, width: 41, height: 40)))
        XCTAssertFalse(LoomMirrorReplay.contains(.null, clip))
        XCTAssertTrue(LoomMirrorReplay.intersects(clip, CGRect(x: 39, y: 0, width: 4, height: 4)))
        XCTAssertFalse(LoomMirrorReplay.intersects(clip, CGRect(x: 40, y: 0, width: 4, height: 4)))
        XCTAssertFalse(LoomMirrorReplay.intersects(clip, .zero))
        XCTAssertFalse(LoomMirrorReplay.intersects(clip, .null))
    }
}
