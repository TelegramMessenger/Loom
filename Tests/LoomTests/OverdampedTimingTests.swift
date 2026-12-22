import LoomCoreAnimation
import XCTest

final class OverdampedTimingTests: XCTestCase {
    func testOverdampedSpringUsesBothDecayRatesWithoutTimeRemapping() {
        let timing = LoomAnimationTiming(kind: .spring(mass: 1, stiffness: 4, damping: 5), duration: 3, delay: 0)
        let expected = 1 - (4 * exp(-1.0) - exp(-4.0)) / 3
        XCTAssertEqual(timing.progress(at: 1), expected, accuracy: 1e-10)
    }

    func testNegativeBounceIsSlowerThanCriticalDamping() {
        let critical = LoomAnimationTiming.spring(response: 0.5, bounce: 0)
        let overdamped = LoomAnimationTiming.spring(response: 0.5, bounce: -0.5)
        XCTAssertLessThan(overdamped.progress(at: 0.1), critical.progress(at: 0.1))
    }
}
