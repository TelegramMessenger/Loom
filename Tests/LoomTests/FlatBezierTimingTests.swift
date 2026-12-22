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
}
