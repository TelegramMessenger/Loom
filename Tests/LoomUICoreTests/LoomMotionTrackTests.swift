import XCTest
import LoomCore
@testable import LoomUICore

final class LoomMotionTrackTests: XCTestCase {
    func testDelayAndNamedTiming() throws {
        let curve = LoomCurve.timed(.named("easeInOut"), duration: 2, delay: 0.5)
        let track = try XCTUnwrap(LoomMotionTrack(curve: curve, begin: 10))
        XCTAssertEqual(track.begin, 10.5)
        XCTAssertEqual(track.end, 12.5)
        XCTAssertEqual(track.sample(10.25), 0)
        XCTAssertEqual(track.sample(11), 0.12916, accuracy: 0.00001)
        XCTAssertEqual(track.sample(11.5), 0.5, accuracy: 0.00001)
        XCTAssertEqual(track.sample(12.5), 1)
    }

    func testCriticallyDampedSpringRetimesNaturalPlayback() throws {
        let frequency = 2 * Double.pi / 0.6
        let curve = LoomCurve(kind: .spring(mass: 1, stiffness: frequency * frequency, damping: 2 * frequency, springDuration: 1.6),
                              duration: 1.15, delay: 0)
        let track = try XCTUnwrap(LoomMotionTrack(curve: curve))
        XCTAssertEqual(track.sample(0.115), 0.5, accuracy: 0.003)
        XCTAssertEqual(track.sample(0.35), 0.96, accuracy: 0.004)
        XCTAssertLessThan(track.sample(1.14), 1)
        XCTAssertEqual(track.sample(1.15), 1)
    }

    func testSpringInitialVelocityAndOverdamping() throws {
        let curve = LoomCurve(kind: .spring(mass: 1, stiffness: 25, damping: 13, springDuration: 2),
                              duration: 2, delay: 0, initialVelocity: 2)
        let track = try XCTUnwrap(LoomMotionTrack(curve: curve))
        XCTAssertEqual(track.sample(0.0001) / 0.0001, 2, accuracy: 0.001)
        XCTAssertEqual(track.sample(0.25), 0.423521819, accuracy: 0.000001)
        let bouncy = LoomCurve(kind: .spring(mass: 1, stiffness: 100, damping: 2), duration: 1, delay: 0)
        XCTAssertGreaterThan(try XCTUnwrap(LoomMotionTrack(curve: bouncy)).sample(0.3), 1)
    }

    func testNaturalSpringSettlingEndIncludesDelayAndInitialVelocity() throws {
        let curve = LoomCurve(kind: .spring(mass: 1, stiffness: 16, damping: 4),
                              duration: 0, delay: 0.25, initialVelocity: 2)
        let track = try XCTUnwrap(LoomMotionTrack(curve: curve, begin: 10))
        let expectedDuration = 3.45387763949107
        XCTAssertEqual(track.begin, 10.25)
        XCTAssertEqual(track.end, 10.25 + expectedDuration, accuracy: 1e-12)
        XCTAssertEqual(track.sample(track.begin + 0.5), 1 - exp(-1) * cos(sqrt(12) * 0.5), accuracy: 1e-12)
        XCTAssertNotEqual(track.sample(track.end - 0.01), 1)
        XCTAssertEqual(track.sample(track.end), 1)
    }

    func testNaturalCriticalSpringSkipsBriefCrossingsOfTheDestination() throws {
        for (velocity, expected) in [(0.0, 2.4), (4, 1.8), (5, 1.6)] {
            let curve = LoomCurve(kind: .spring(mass: 1, stiffness: 16, damping: 8),
                                  duration: 0.5, delay: 0, initialVelocity: velocity)
            let track = try XCTUnwrap(LoomMotionTrack(curve: curve))
            XCTAssertEqual(track.end, expected)
            XCTAssertEqual(track.sample(expected), 1)
        }
    }

    func testSpringCaseAndDefaultVelocity() throws {
        let kind = LoomCurve.Kind.spring(mass: 1, stiffness: 16, damping: 8, springDuration: 1)
        guard case let .spring(mass, stiffness, damping, springDuration) = kind else { return XCTFail() }
        XCTAssertEqual(mass, 1)
        XCTAssertEqual(stiffness, 16)
        XCTAssertEqual(damping, 8)
        XCTAssertEqual(springDuration, 1)
        let curve = LoomCurve(kind: kind, duration: 2, delay: 0)
        XCTAssertEqual(curve.initialVelocity.bitPattern, Double(0).bitPattern)
        let track = try XCTUnwrap(LoomMotionTrack(curve: curve))
        for elapsed in [0.125, 0.25, 0.5, 1.75] {
            let time = elapsed / 2
            let expected = 1 - exp(-4 * time) * (1 + 4 * time)
            XCTAssertEqual(Double(track.sample(elapsed)).bitPattern, expected.bitPattern)
        }
    }

    func testSampledTrackInterpolatesOvershootAndClampsTime() throws {
        let track = try XCTUnwrap(LoomMotionTrack(begin: 10, end: 12, times: [0, 0.25, 0.75, 1], fractions: [0, -0.25, 1.25, 1]))
        XCTAssertEqual(track.sample(9), 0)
        XCTAssertEqual(track.sample(10.5), -0.25)
        XCTAssertEqual(track.sample(11), 0.5)
        XCTAssertEqual(track.sample(11.5), 1.25)
        XCTAssertEqual(track.sample(13), 1)
    }

    func testInvalidTimingIsRejected() {
        XCTAssertNil(LoomMotionTrack(begin: 1, end: 1, times: [0, 1], fractions: [0, 1]))
        XCTAssertNil(LoomMotionTrack(begin: 0, end: 1, times: [0, 0, 1], fractions: [0, 0.2, 1]))
        XCTAssertNil(LoomMotionTrack(begin: 0, end: 1, times: [0, 0.5, 1], fractions: [0, .nan, 1]))
        XCTAssertNil(LoomMotionTrack(begin: 0, end: 1, times: [0, 1], fractions: [0, 0.9]))
        let invalid = LoomCurve(kind: .spring(mass: 0, stiffness: 1, damping: 0), duration: 1, delay: 0)
        XCTAssertNil(LoomMotionTrack(curve: invalid))
        let invalidVelocity = LoomCurve(kind: .spring(mass: 1, stiffness: 16, damping: 8),
                                        duration: 1, delay: 0, initialVelocity: .infinity)
        XCTAssertNil(LoomMotionTrack(curve: invalidVelocity))
    }
}
