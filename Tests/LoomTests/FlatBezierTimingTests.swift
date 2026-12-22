import LoomCoreAnimation
import XCTest

final class FlatBezierTimingTests: XCTestCase {
    func testFlatStartPreservesEarlyProgress() {
        let value = LoomAnimationTiming.bezier(0, 1, 0, 1, 0.000001)
        XCTAssertEqual(value, 0.029701, accuracy: 1e-6)
    }

    func testFlatEndPreservesLateProgress() {
        let value = LoomAnimationTiming.bezier(1, 0, 1, 0, 0.999999)
        XCTAssertEqual(value, 0.970299, accuracy: 1e-6)
    }

    func testStationaryMidpointAndNearbySamples() {
        for t in [0.49, 0.5, 0.51] {
            let offset = t - 0.5
            let x = 0.5 + 4 * offset * offset * offset
            XCTAssertEqual(LoomAnimationTiming.bezier(1, 0, 0, 1, x), t * t * (3 - 2 * t), accuracy: 1e-7)
        }
    }
}
