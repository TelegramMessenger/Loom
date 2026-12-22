import LoomCoreAnimation
import XCTest

final class RepeatBoundaryTests: XCTestCase {
    func testReplicaStartsAtTheRepresentedCopyStart() throws {
        for (start, delay, index) in [(10.0, 0.1, 1), (1.0, 0.1, 1), (-10.0, -0.1, 3), (-1.0, 0.25, 4)] {
            let replica = try XCTUnwrap(ReplicaPhase(duration: 1, delay: delay))
            let first = start + Double(index) * delay
            XCTAssertEqual(replica.state(at: first.nextDown, start: start, copyIndex: index), .inactive(untilStart: first - first.nextDown))
            XCTAssertEqual(replica.localElapsed(at: first, start: start, copyIndex: index), 0)
            XCTAssertEqual(replica.state(at: first, start: start, copyIndex: index), .active(elapsed: 0, cycle: 0, phase: 0, reversed: false))
            XCTAssertGreaterThan(try XCTUnwrap(replica.localElapsed(at: first.nextUp, start: start, copyIndex: index)), 0)
        }
    }

    func testReplicaEndsOnTheForwardHalfCycle() throws {
        for (start, delay) in [(0.1, 0.25), (-0.1, -0.25), (-10.0, 0.1)] {
            for count in [0.5, 1.5, 2.5, 5.5] {
                let replica = try XCTUnwrap(ReplicaPhase(duration: 0.4, delay: delay, repeatCount: count, autoreverses: true))
                let end = start + delay + replica.activeDuration
                guard case let .active(_, cycle, phase, reversed) = replica.state(at: end.nextDown, start: start, copyIndex: 1) else {
                    XCTFail("Finished before \(end)")
                    continue
                }
                XCTAssertEqual(cycle, Int(count))
                XCTAssertGreaterThan(phase, 0.99)
                XCTAssertFalse(reversed)
                XCTAssertEqual(replica.state(at: end, start: start, copyIndex: 1), .finished(phase: 1, reversed: false))
            }
        }
    }

    func testReplicaRepeatsAndTurnsAcrossZero() throws {
        let replica = try XCTUnwrap(ReplicaPhase(duration: 0.1, delay: 0.25, repeatCount: 2, autoreverses: true))
        let first = -0.5 + replica.delay
        let boundary = first + replica.cycleDuration
        let turn = first + 1.5 * replica.cycleDuration
        func state(_ timestamp: Double) -> ReplicaPhase.State? {
            replica.state(at: timestamp, start: -0.5, copyIndex: 1)
        }
        guard case .active(_, 0, _, true) = state(boundary.nextDown) else { return XCTFail() }
        XCTAssertEqual(state(boundary), .active(elapsed: replica.cycleDuration, cycle: 1, phase: 0, reversed: false))
        XCTAssertEqual(state(turn), .active(elapsed: 1.5 * replica.cycleDuration, cycle: 1, phase: 1, reversed: false))
        guard case .active(_, 1, _, true) = state(turn.nextUp) else { return XCTFail() }
    }

    func testReplicaFinishesAtTheRequestedFractionOfTheReturn() throws {
        let replica = try XCTUnwrap(ReplicaPhase(duration: 0.01, repeatCount: 1.75, autoreverses: true))
        XCTAssertEqual(replica.state(at: replica.activeDuration, start: 0, copyIndex: 0), .finished(phase: 0.5, reversed: true))
    }

    func testReplicaKeepsIntervalsSmallerThanTheClockStep() throws {
        let brief = try XCTUnwrap(ReplicaPhase(duration: 1e-16))
        XCTAssertEqual(brief.state(at: 1, start: 1, copyIndex: 0), .active(elapsed: 0, cycle: 0, phase: 0, reversed: false))
        let delayed = try XCTUnwrap(ReplicaPhase(duration: 1, delay: 1e-16))
        XCTAssertEqual(delayed.localElapsed(at: 10, start: 10, copyIndex: 1), -1e-16)
        XCTAssertEqual(delayed.state(at: 10, start: 10, copyIndex: 1), .inactive(untilStart: 1e-16))
        let early = try XCTUnwrap(ReplicaPhase(duration: 1e-16, delay: -1e-16, autoreverses: true))
        XCTAssertEqual(early.localElapsed(at: 1 + early.delay, start: 1, copyIndex: 1), 0)
        XCTAssertEqual(early.state(at: 1, start: 1, copyIndex: 1), .active(elapsed: 1e-16, cycle: 0, phase: 1, reversed: false))
        let forever = try XCTUnwrap(ReplicaPhase(duration: 1, repeatCount: .infinity, autoreverses: true))
        XCTAssertEqual(forever.state(at: 0x1p53, start: 0, copyIndex: 0), .active(elapsed: 0x1p53, cycle: 1 << 52, phase: 0, reversed: false))
    }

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
