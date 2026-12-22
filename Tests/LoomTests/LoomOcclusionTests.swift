import LoomGeometry
import XCTest

final class LoomOcclusionTests: XCTestCase {
    private func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> LoomRect {
        LoomRect(x: x, y: y, width: width, height: height)
    }

    func testRectContainmentAndIntersection() {
        let cover = rect(0, 0, 100, 80)
        XCTAssertTrue(cover.contains(rect(10, 10, 20, 20)))
        XCTAssertTrue(cover.contains(rect(0, 0, 100, 80)))
        XCTAssertFalse(cover.contains(rect(-1, 10, 20, 20)))
        XCTAssertFalse(cover.contains(rect(10, 10, 20, 20), slop: 11))
        XCTAssertTrue(cover.contains(rect(10, 10, 20, 20), slop: 10))
        XCTAssertTrue(cover.intersects(rect(90, 70, 20, 20)))
        XCTAssertFalse(cover.intersects(rect(100, 0, 10, 10)))
        XCTAssertFalse(cover.intersects(.null))
        XCTAssertEqual(cover.union(rect(80, 60, 40, 40)), rect(0, 0, 120, 100))
        XCTAssertEqual(LoomRect.null.union(cover), cover)
        XCTAssertFalse(cover.contains(LoomRect.zero))
        XCTAssertFalse(LoomRect.null.contains(cover))
    }

    func testOpaqueCoverRequiresStrictInterior() {
        let cover = LoomCover(rect: rect(0, 0, 100, 100))
        XCTAssertTrue(cover.covers(rect(10, 10, 20, 20), slop: 1))
        XCTAssertFalse(cover.covers(rect(0, 10, 20, 20), slop: 1))
        XCTAssertFalse(cover.covers(rect(10, 10, 90, 20), slop: 1))
        XCTAssertFalse(cover.covers(rect(10, 10, 20, 20), slop: 11))
        XCTAssertTrue(LoomOcclusion.covers(rect(20, 20, 10, 10), by: [cover], slop: 1))
        XCTAssertFalse(LoomOcclusion.covers(rect(20, 20, 10, 10), by: [], slop: 1))
    }

    func testRoundedCornersLeaveUncoveredGaps() {
        let cover = LoomCover(rect: rect(0, 0, 100, 80), minXMinY: 18, maxXMinY: 18)
        XCTAssertTrue(cover.covers(rect(20, 20, 60, 40), slop: 1))
        XCTAssertFalse(cover.covers(rect(2, 2, 10, 10), slop: 1))
        XCTAssertFalse(cover.covers(rect(88, 2, 10, 10), slop: 1))
        XCTAssertTrue(cover.covers(rect(2, 30, 10, 10), slop: 1))
        XCTAssertFalse(cover.covers(rect(4, 4, 10, 10), slop: 1))
        XCTAssertTrue(cover.covers(rect(20, 20, 60, 10), slop: 1))
        let pill = LoomCover(rect: rect(0, 0, 40, 40), minXMinY: 20, maxXMinY: 20, maxXMaxY: 20, minXMaxY: 20)
        XCTAssertFalse(pill.covers(rect(16, 16, 8, 8), slop: 0))
        XCTAssertEqual(pill.minXMinY, 20)
    }

    func testPartialCoverAndClip() {
        let cover = LoomCover(rect: rect(0, 40, 100, 60))
        XCTAssertFalse(cover.covers(rect(10, 20, 30, 40), slop: 1))
        XCTAssertTrue(cover.covers(rect(10, 50, 30, 20), slop: 1))
        XCTAssertEqual(LoomOcclusion.visible(rect(10, 20, 30, 40), in: rect(0, 0, 100, 100)), rect(10, 20, 30, 40))
        XCTAssertEqual(LoomOcclusion.visible(rect(-10, 20, 30, 40), in: rect(0, 0, 100, 100)), rect(0, 20, 20, 40))
        XCTAssertTrue(LoomOcclusion.visible(rect(200, 0, 10, 10), in: rect(0, 0, 100, 100)).isNull)
        let visible = LoomOcclusion.visible(rect(10, 20, 30, 40), in: rect(0, 40, 100, 60))
        XCTAssertEqual(visible, rect(10, 40, 30, 20))
        XCTAssertTrue(cover.covers(visible, slop: 0))
        XCTAssertFalse(cover.covers(visible, slop: 1))
    }

    func testTranslucentGapsStayUncoveredWhenCornersAreLarge() {
        let cover = LoomCover(rect: rect(10, 10, 50, 50), minXMinY: 8, maxXMinY: 8, maxXMaxY: 8, minXMaxY: 8)
        XCTAssertFalse(cover.covers(rect(10, 10, 8, 8), slop: 0))
        XCTAssertFalse(cover.covers(rect(52, 10, 8, 8), slop: 0))
        XCTAssertFalse(cover.covers(rect(52, 52, 8, 8), slop: 0))
        XCTAssertFalse(cover.covers(rect(10, 52, 8, 8), slop: 0))
        XCTAssertTrue(cover.covers(rect(20, 20, 20, 20), slop: 1))
        XCTAssertFalse(LoomOcclusion.covers(rect(11, 11, 4, 4), by: [cover], slop: 0))
    }
}
