import LoomCoreAnimation
import XCTest

final class ShimmerTimingTests: XCTestCase {
    func testAMovingBandRepeatsWithoutAPauseFromASharedStart() {
        let timing = LoomShimmerTiming(vertical: false, travel: 240, duration: 1.5, isStatic: false, period: 4)
        XCTAssertEqual(timing.keyPath, "position.x")
        XCTAssertEqual(timing.travel, 240)
        XCTAssertEqual(timing.duration, 1.5)
        XCTAssertNil(timing.period)
        XCTAssertEqual(timing.beginTime, 1)
    }

    func testAStaticHostRestsUntilThePeriodEnds() {
        let timing = LoomShimmerTiming(vertical: true, travel: 60, duration: 1, isStatic: true, period: 4)
        XCTAssertEqual(timing.keyPath, "position.y")
        XCTAssertEqual(timing.period, 4)
        XCTAssertNil(timing.beginTime)
    }
}
