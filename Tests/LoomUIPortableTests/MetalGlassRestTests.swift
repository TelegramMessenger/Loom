@testable import LoomUI
import XCTest

final class MetalGlassRestTests: XCTestCase {
    func testTheWatchRestsAfterMoreThanThirtyIdleFrames() {
        var watch = MetalGlassFrameWatch()
        for frame in 1...30 {
            XCTAssertFalse(watch.rests(drawn: 0, busy: false))
            XCTAssertEqual(watch.idleFrames, frame)
        }
        XCTAssertTrue(watch.rests(drawn: 0, busy: false))
        XCTAssertEqual(watch.idleFrames, 0)
        XCTAssertFalse(watch.rests(drawn: 0, busy: false))
    }

    func testADrawnOrBusyFrameStartsTheCountAgain() {
        for (drawn, busy) in [(1, false), (0, true), (2, true)] {
            var watch = MetalGlassFrameWatch()
            for _ in 0..<30 { _ = watch.rests(drawn: 0, busy: false) }
            XCTAssertFalse(watch.rests(drawn: drawn, busy: busy))
            XCTAssertEqual(watch.idleFrames, 0)
            XCTAssertFalse(watch.rests(drawn: 0, busy: false))
            XCTAssertEqual(watch.idleFrames, 1)
        }
    }

    func testTexturesAreReleasedAFullPauseAfterTheirLastUse() throws {
        var release = MetalGlassTextureRelease()
        XCTAssertEqual(release.used(at: 10, delay: 3), 3)
        XCTAssertNil(release.used(at: 11, delay: 3))
        XCTAssertNil(release.used(at: 12.5, delay: 3))
        XCTAssertEqual(try XCTUnwrap(release.waited(until: 13, delay: 3)), 2.5, accuracy: 1e-12)
        XCTAssertNil(release.used(at: 14, delay: 3))
        XCTAssertEqual(try XCTUnwrap(release.waited(until: 15.5, delay: 3)), 1.5, accuracy: 1e-12)
        XCTAssertNil(release.waited(until: 17, delay: 3))
        XCTAssertEqual(release.used(at: 20, delay: 3), 3)
    }
}
