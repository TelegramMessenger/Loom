import LoomCoreAnimation
import XCTest

final class RepeatBoundaryTests: XCTestCase {
    func testReplicaSwitchesAtTheRepresentedCycleBoundary() throws {
        let phase = try XCTUnwrap(ReplicaPhase(duration: 0.7, repeatCount: 5))
        let boundary = 3 * phase.cycleDuration
        XCTAssertEqual(phase.state(at: boundary, start: 0, copyIndex: 0), .active(elapsed: boundary, cycle: 3, phase: 0, reversed: false))
        guard case let .active(_, cycle, progress, _) = phase.state(at: boundary.nextDown, start: 0, copyIndex: 0) else { return XCTFail() }
        XCTAssertEqual(cycle, 2)
        XCTAssertGreaterThan(progress, 0.99)
    }

    func testRepeatingTrackWrapsOnlyAtTheBoundary() throws {
        let track = LoomScalarTrack(.opacity, .tween(0, 1), duration: 0.1, repeats: true)
        let boundary = 5 * track.duration
        XCTAssertGreaterThan(try XCTUnwrap(track.sample(elapsed: boundary.nextDown)), 0.99)
        XCTAssertEqual(track.sample(elapsed: boundary), 0)
        XCTAssertLessThan(try XCTUnwrap(track.sample(elapsed: boundary.nextUp)), 0.01)
    }
}
