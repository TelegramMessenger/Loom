import LoomCore
import XCTest
@testable import LoomUI

final class RowMotionOriginTests: XCTestCase {
    private func places(_ heights: [CGFloat], scroll: CGFloat = 0) -> LoomRowPlaces {
        var top: CGFloat = 0
        return LoomRowPlaces(offsets: heights.map { height in defer { top += height }; return top }, heights: heights, scroll: scroll)
    }

    private func origin(_ old: LoomRowPlaces, _ new: LoomRowPlaces, top: CGFloat = 10, anchor: Int? = nil) throws -> LoomRowMotionOrigin {
        try XCTUnwrap(LoomRowMotionOrigin(from: old, to: new, top: top, anchor: anchor))
    }

    func testTheFirstShownRowHoldsTheOthersUnlessOneIsGiven() throws {
        let old = places([40, 40, 40, 40], scroll: 60)
        XCTAssertEqual(try origin(old, old).anchor, 1)
        XCTAssertEqual(try origin(old, old, top: 0).anchor, 1)
        XCTAssertEqual(try origin(old, old, anchor: 3).anchor, 3)
        XCTAssertNil(LoomRowMotionOrigin(from: old, to: old, top: 0, anchor: 4))
        XCTAssertNil(LoomRowMotionOrigin(from: old, to: old, top: 0, anchor: -1))
        XCTAssertNil(LoomRowMotionOrigin(from: places([40], scroll: 90), to: places([40]), top: 0, anchor: nil))
    }

    func testEveryOtherRowStartsWhereItWasOnScreen() throws {
        let old = places([40, 30, 50, 40], scroll: 45), new = places([40, 80, 50, 40], scroll: 70)
        let motion = try origin(old, new)
        XCTAssertEqual(motion.anchor, 0)
        let held = try origin(old, new, anchor: 1)
        for row in [0, 2, 3] {
            let before = old.offsets[row] - old.scroll, now = new.offsets[row] - new.scroll
            XCTAssertEqual(now + (try XCTUnwrap(held.shift(of: row, count: 4))), before, "row \(row)")
        }
        XCTAssertNil(held.shift(of: 1, count: 4))
        XCTAssertNil(held.shift(of: 0, count: 5))
    }

    func testTheTrailReachesEveryRowThatMoves() throws {
        let motion = try origin(places([40, 30, 50], scroll: 0), places([40, 80, 50], scroll: 20), anchor: 1)
        XCTAssertEqual([motion.above, motion.below], [20, -30])
        XCTAssertEqual([motion.reach.low, motion.reach.high], [-20, 30])
        let still = try origin(places([40, 30]), places([40, 30]))
        XCTAssertEqual([still.reach.low, still.reach.high], [0, 0])
    }

    func testOnlyAResizedAnchorNeedsItsOldPicture() throws {
        XCTAssertTrue(try origin(places([40, 30]), places([40.6, 30])).resizesAnchor)
        XCTAssertFalse(try origin(places([40, 30]), places([40.5, 30])).resizesAnchor)
        XCTAssertFalse(try origin(places([40, 30]), places([40, 90])).resizesAnchor)
    }

    func testANewViewOfARowStartsAtTheOldPlaceAndSize() throws {
        let old = places([40, 30, 50]), new = places([40, 80, 50])
        let motion = try origin(old, new, anchor: 0)
        let center = CGPoint(x: 100, y: 80), size = CGSize(width: 200, height: 80)
        func place(_ row: Int, _ part: CGFloat?) -> (center: CGPoint, size: CGSize)? {
            motion.place(of: row, offsets: new.offsets, heights: new.heights, partHeight: part, center: center, size: size)
        }
        for part in [nil, 80.4] as [CGFloat?] {
            XCTAssertEqual(place(1, part)?.center, CGPoint(x: 100, y: 55))
            XCTAssertEqual(place(1, part)?.size, CGSize(width: 200, height: 30))
        }
        XCTAssertEqual(place(1, 20)?.center, center)
        XCTAssertEqual(place(1, 20)?.size, size)
        XCTAssertEqual(place(2, nil)?.center, CGPoint(x: 100, y: 30))
        XCTAssertNil(place(3, nil))
        XCTAssertNil(place(-1, nil))
        XCTAssertNil(motion.place(of: 2, offsets: [0, 40], heights: [40, 80], partHeight: nil, center: center, size: size))
    }

    func testTheOldPictureOfAGrowingRowGivesWayFirst() {
        let grows = LoomRowGhost(from: CGSize(width: 10, height: 20), to: CGSize(width: 10, height: 30))
        XCTAssertTrue(grows.grows)
        XCTAssertEqual([grows.leaves, grows.arrives], [0...0.2, 0.08...0.4])
        for height in [20, 5] as [CGFloat] {
            let shrinks = LoomRowGhost(from: CGSize(width: 10, height: 20), to: CGSize(width: 90, height: height))
            XCTAssertFalse(shrinks.grows)
            XCTAssertEqual([shrinks.leaves, shrinks.arrives], [0.45...1, 0.3...0.75])
        }
    }
}
