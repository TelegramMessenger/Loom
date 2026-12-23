import Foundation
@testable import LoomUI
import XCTest

final class ImageReleaseModelTests: XCTestCase {
    private final class Picture {}

    func testOnlyFiniteNonNegativeDelaysArm() {
        XCTAssertEqual(LoomImageReleasePlan.validDelay(0), 0)
        XCTAssertEqual(LoomImageReleasePlan.validDelay(2.5), 2.5)
        for delay in [nil, -0.1, TimeInterval.nan, .infinity, -.infinity] {
            XCTAssertNil(LoomImageReleasePlan.validDelay(delay))
        }
    }

    func testThumbnailsShrinkToTheSideAndNeverGrow() {
        func size(_ width: Int, _ height: Int) -> [Int]? {
            LoomImageReleasePlan.thumbnailSize(width: width, height: height, side: 24).map { [$0.width, $0.height] }
        }
        XCTAssertEqual(size(64, 64), [24, 24])
        XCTAssertEqual(size(100, 50), [24, 12])
        XCTAssertEqual(size(10000, 1), [24, 1])
        XCTAssertEqual(size(1, 10000), [1, 24])
        XCTAssertEqual(size(6, 3), [6, 3])
        XCTAssertNil(size(0, 10))
        XCTAssertNil(size(10, -1))
    }

    func testRepeatedImagesShareOneThumbnailEvenWhenItIsMissing() {
        let first = Picture(), second = Picture()
        var made = 0
        let thumbnails = LoomImageReleasePlan.reusingRepeats([first, second, first, second]) { image -> Int? in
            made += 1
            return image === first ? made : nil
        }
        XCTAssertEqual(thumbnails, [1, nil, 1, nil])
        XCTAssertEqual(made, 2)
        XCTAssertEqual(LoomImageReleasePlan.reusingRepeats([first]) { _ in 7 }, [7])
    }

    func testACurrentBatchFinishesOnce() throws {
        var cycle = LoomImageReleaseCycle<String>()
        let batch = try XCTUnwrap(cycle.start(["a", "b"]))
        XCTAssertEqual(cycle.finish(batch, thumbnails: 2, showsImages: false), ["a", "b"])
        XCTAssertNil(cycle.finish(batch, thumbnails: 2, showsImages: false))
    }

    func testShowingAndHidingAgainDropsTheEarlierBatch() throws {
        var cycle = LoomImageReleaseCycle<String>()
        let stale = try XCTUnwrap(cycle.start(["a"]))
        cycle.cancel()
        XCTAssertNil(cycle.finish(stale, thumbnails: 1, showsImages: false))
        let current = try XCTUnwrap(cycle.start(["b"]))
        XCTAssertNil(cycle.finish(stale, thumbnails: 1, showsImages: false))
        XCTAssertEqual(cycle.finish(current, thumbnails: 1, showsImages: false), ["b"])
    }

    func testANewerBatchReplacesTheOlderOne() throws {
        var cycle = LoomImageReleaseCycle<String>()
        let older = try XCTUnwrap(cycle.start(["a"]))
        let newer = try XCTUnwrap(cycle.start(["b"]))
        XCTAssertNil(cycle.finish(older, thumbnails: 1, showsImages: false))
        XCTAssertEqual(cycle.finish(newer, thumbnails: 1, showsImages: false), ["b"])
        XCTAssertNil(cycle.start([]))
    }

    func testAVisibleViewOrAWrongCountFinishesNothing() throws {
        var cycle = LoomImageReleaseCycle<String>()
        let batch = try XCTUnwrap(cycle.start(["a"]))
        XCTAssertNil(cycle.finish(batch, thumbnails: 1, showsImages: true))
        XCTAssertNil(cycle.finish(batch, thumbnails: 2, showsImages: false))
        XCTAssertNil(cycle.finish(batch, thumbnails: 1, showsImages: false))
    }
}
