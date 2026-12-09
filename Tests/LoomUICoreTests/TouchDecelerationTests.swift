import XCTest
import Foundation
@testable import LoomUICore

final class TouchDecelerationTests: XCTestCase {
    private func makeDecel(offset: CGFloat, velocity: CGFloat,
                           min: CGFloat = 0, max: CGFloat = 1000) -> LoomTouchDeceleration {
        LoomTouchDeceleration(offset: offset, velocity: velocity, min: min, max: max,
                     rate: 0.998, vScale: 1)
    }

    func testDecayIsRateToThePowerOfMilliseconds() {
        XCTAssertEqual(LoomTouchDeceleration.decay(dtMs: 16.667, rate: 0.998), 0.967183, accuracy: 1e-5)
    }

    func testInBoundsStepAdvancesByAnalyticIncrementAndDecaysVelocity() {
        var d = makeDecel(offset: 0, velocity: 2.0)
        let settled = d.step(dtMs: 16.667).settled
        XCTAssertFalse(settled)
        XCTAssertEqual(d.offset, 32.7514, accuracy: 1e-3)
        XCTAssertEqual(d.velocity, 1.934366, accuracy: 1e-4)
    }

    func testNearZeroVelocityInBoundsSettles() {
        var d = makeDecel(offset: 500, velocity: 0.005)
        XCTAssertTrue(d.step(dtMs: 16.667).settled)
    }

    func testOverscrolledAtRestSpringsTowardEdge() {
        var d = makeDecel(offset: 1010, velocity: 0)
        _ = d.step(dtMs: 16.667)
        XCTAssertLessThan(d.offset, 1010)
        XCTAssertGreaterThan(d.offset, 1000)
    }

    func testCrossesBoundaryMidFrameThenSprings() {
        var d = makeDecel(offset: 40, velocity: 2.0, min: 0, max: 50)
        let settled = d.step(dtMs: 16.667).settled
        XCTAssertFalse(settled)
        XCTAssertGreaterThan(d.offset, 50)
        XCTAssertLessThan(d.offset, 72.75)
    }

    func testAReleaseAlreadyPastTheEdgeIsBouncingFromLift() {
        let flight = LoomTouchFlight(at: 10, from: -24, velocity: 0, rate: 0.998, vScale: 1,
                                     maxY: 1000, bounceTop: true, bounceBottom: true,
                                     frames: LoomGlideFrames(phase: 10, period: 1.0 / 60))
        XCTAssertEqual(flight.bounceTime, 10)
        XCTAssertEqual(flight.last.offset, 0)
    }

    func testBounceEventuallySettlesAtEdge() {
        var d = makeDecel(offset: 1010, velocity: 2.0)
        var settled = false
        for _ in 0..<600 where !settled { settled = d.step(dtMs: 16.667).settled }
        XCTAssertTrue(settled)
        XCTAssertEqual(d.offset, 1000, accuracy: 0.5)
    }

    func test_springDoesNotApplyTheVelocityScale() {
        func springOnly(vScale: CGFloat) -> CGFloat {
            var d = LoomTouchDeceleration(offset: -100, velocity: -0.5, min: 0, max: 1000,
                                 rate: 0.998, vScale: vScale)
            _ = d.step(dtMs: 16.667)
            return d.offset
        }
        XCTAssertEqual(springOnly(vScale: 1.0), springOnly(vScale: 4.0), accuracy: 1e-12,
                       "an overscrolled spring-back is independent of vScale")
    }

    func test_freeDecelerationDoesApplyTheVelocityScale() {
        func freeOnly(vScale: CGFloat) -> CGFloat {
            var d = LoomTouchDeceleration(offset: 100, velocity: 2.0, min: 0, max: 100_000,
                                 rate: 0.998, vScale: vScale)
            _ = d.step(dtMs: 16.667)
            return d.offset
        }
        XCTAssertGreaterThan(freeOnly(vScale: 4.0), freeOnly(vScale: 1.0) + 1.0,
                             "vScale multiplies the free-deceleration distance")
    }

    func test_stepReportsWhenItEndedTheDeceleration() {
        var settling = LoomTouchDeceleration(offset: 500, velocity: 0.001, min: 0, max: 100_000,
                                    rate: 0.998, vScale: 1)
        XCTAssertTrue(settling.step(dtMs: 16.667).endedDeceleration, "settled")

        var crossing = LoomTouchDeceleration(offset: 990, velocity: 2.0, min: 0, max: 1000,
                                    rate: 0.998, vScale: 1)
        XCTAssertTrue(crossing.step(dtMs: 16.667).endedDeceleration, "crossed the edge into the spring")

        var coasting = LoomTouchDeceleration(offset: 500, velocity: 2.0, min: 0, max: 100_000,
                                    rate: 0.998, vScale: 1)
        XCTAssertFalse(coasting.step(dtMs: 16.667).endedDeceleration, "still coasting in bounds")
    }

    func test_releaseExactlyOnTheMinEdge_bouncesOffThatEdge() {
        var d = makeDecel(offset: 0, velocity: -2.0, min: 0, max: 1000)
        _ = d.step(dtMs: 1000.0 / 120.0)
        XCTAssertLessThan(d.offset, 0, "the residual velocity carries it past the min edge it was released on")

        var settled = false
        for _ in 0..<600 where !settled { settled = d.step(dtMs: 1000.0 / 120.0).settled }
        XCTAssertTrue(settled)
        XCTAssertEqual(d.offset, 0, accuracy: 0.001, "it comes back to the edge it bounced off")
    }

    func test_releaseExactlyOnTheMaxEdge_bouncesOffThatEdge() {
        var d = makeDecel(offset: 1000, velocity: 2.0, min: 0, max: 1000)
        _ = d.step(dtMs: 1000.0 / 120.0)
        XCTAssertGreaterThan(d.offset, 1000)

        var settled = false
        for _ in 0..<600 where !settled { settled = d.step(dtMs: 1000.0 / 120.0).settled }
        XCTAssertTrue(settled)
        XCTAssertEqual(d.offset, 1000, accuracy: 0.001)
    }
}
