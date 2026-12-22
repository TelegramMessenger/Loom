import LoomCoreAnimation
import XCTest

final class SpringRestDecayTests: XCTestCase {
    func testRestTimeBoundsTheSlowTailOfAnOverdampedSpring() throws {
        for damping in [1e8, 1e10] {
            let rest = try XCTUnwrap(SpringRest(mass: 1, stiffness: 1, damping: damping, displacement: 1, initialVelocity: 0))
            let spring = try XCTUnwrap(StrokeSpring(mass: 1, stiffness: 1, damping: damping, displacement: 1, initialVelocity: 0))
            guard case let .settled(time) = rest.restTime(displacementTolerance: 0.01, speedTolerance: 0.01) else { return XCTFail("Missing finite rest time for damping \(damping)") }
            let sample = try XCTUnwrap(spring.sample(at: time))
            XCTAssertLessThanOrEqual(abs(sample.position), 0.01 + 1e-14)
            XCTAssertLessThanOrEqual(abs(sample.velocity), 0.01)
            XCTAssertGreaterThan(try XCTUnwrap(spring.sample(at: time * 0.99)).position, 0.01)
        }
    }
}
