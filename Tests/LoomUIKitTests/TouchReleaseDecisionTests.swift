#if os(iOS)
import XCTest
@testable import LoomUI

final class TouchReleaseDecisionTests: XCTestCase {

    private func recognizer(_ v: CGFloat) -> CGPoint { CGPoint(x: 0, y: -v * 1000) }

    private func releasedVelocity(_ outcome: LoomTouchReleaseDecision.Outcome) -> CGPoint? {
        if case let .decelerate(velocity, _) = outcome { return velocity }
        return nil
    }

    func test_beganOnlyFlick_releasesAtFullVelocity_becauseTheBlendIsGuarded() throws {
        var d = LoomTouchReleaseDecision()
        d.beginGesture()
        d.note(recognizerVelocity: recognizer(3.0), translation: CGPoint(x: 0, y: -12))
        let out = d.release(recognizerVelocity: recognizer(3.0), at: 0)

        XCTAssertEqual(try XCTUnwrap(releasedVelocity(out)).y, 3.0, accuracy: 1e-9,
                       "no .changed event ⇒ previous is zero ⇒ UIKit skips the blend entirely (0x179f94c)")
    }

    func test_beganOnlyFlick_nonVacuity_theUnguardedBlendWouldBeAQuarter() {
        var d = LoomTouchReleaseDecision()
        d.beginGesture()
        d.note(recognizerVelocity: recognizer(3.0), translation: CGPoint(x: 0, y: -12))
        let unguarded = LoomTouchReleaseDecision.previousWeight * d.previous.y
            + LoomTouchReleaseDecision.latestWeight * d.latest.y

        XCTAssertEqual(unguarded, 0.75, accuracy: 1e-9, "0.75·0 + 0.25·3.0 — a quarter of the flick")
        XCTAssertNotEqual(unguarded, 3.0, accuracy: 1e-9)
    }

    func test_oneChangedEvent_blendsBeganAndChanged() throws {
        var d = LoomTouchReleaseDecision()
        d.beginGesture()
        d.note(recognizerVelocity: recognizer(2.0), translation: CGPoint(x: 0, y: -12))
        d.note(recognizerVelocity: recognizer(4.0), translation: CGPoint(x: 0, y: -40))
        let out = d.release(recognizerVelocity: recognizer(4.0), at: 0)

        XCTAssertEqual(try XCTUnwrap(releasedVelocity(out)).y, 0.75 * 2.0 + 0.25 * 4.0, accuracy: 1e-9)
    }

    func test_manyChangedEvents_matchTheLastTwoSamples() throws {
        var d = LoomTouchReleaseDecision()
        d.beginGesture()
        for (i, v) in [1.0, 2.0, 3.0, 4.0, 5.0, 6.0].enumerated() {
            d.note(recognizerVelocity: recognizer(CGFloat(v)),
                   translation: CGPoint(x: 0, y: CGFloat(-12 * (i + 1))))
        }
        let out = d.release(recognizerVelocity: recognizer(6.0), at: 0)

        XCTAssertEqual(try XCTUnwrap(releasedVelocity(out)).y, 0.75 * 5.0 + 0.25 * 6.0, accuracy: 1e-9)
    }

    func test_threshold_readsTheRawLatestSample_notTheBlendedOne() throws {
        var d = LoomTouchReleaseDecision()
        d.beginGesture()
        d.note(recognizerVelocity: recognizer(0.1), translation: CGPoint(x: 0, y: -12))
        d.note(recognizerVelocity: recognizer(0.5), translation: CGPoint(x: 0, y: -20))
        let out = d.release(recognizerVelocity: recognizer(0.5), at: 0)

        XCTAssertEqual(try XCTUnwrap(releasedVelocity(out)).y, 0.2, accuracy: 1e-9,
                       "decelerates on the RAW 0.5, at the BLENDED 0.2 (0x179f6d8 precedes 0x179f94c)")
    }

    func test_threshold_nonVacuity_theBlendedValueWouldHaveStopped() {
        let blended: CGFloat = 0.75 * 0.1 + 0.25 * 0.5
        XCTAssertLessThan(blended * blended, LoomTouchReleaseDecision.decelerateThresholdSquared,
                          "the blended value fails the threshold — so the test above is not vacuous")
    }

    func test_threshold_isTwoDimensional() {
        var d = LoomTouchReleaseDecision()
        d.beginGesture()
        d.note(recognizerVelocity: CGPoint(x: -200, y: -200), translation: CGPoint(x: 8, y: -8))
        let out = d.release(recognizerVelocity: CGPoint(x: -200, y: -200), at: 0)

        XCTAssertNotNil(releasedVelocity(out), "0.2² + 0.2² = 0.08 ≥ 0.0625")
        XCTAssertLessThan(0.2 * 0.2, LoomTouchReleaseDecision.decelerateThresholdSquared,
                          "non-vacuity: a per-axis test would have stopped")
    }

    func test_aSlowAxisRidesAFastOneBecauseTheThresholdIsJoint() throws {
        var d = LoomTouchReleaseDecision()
        d.beginGesture()
        d.note(recognizerVelocity: CGPoint(x: -50, y: -2000), translation: CGPoint(x: -1, y: -40))
        let out = d.release(recognizerVelocity: CGPoint(x: -50, y: -2000), at: 0)

        let v = try XCTUnwrap(releasedVelocity(out))
        XCTAssertEqual(v.x, 0.05, accuracy: 1e-9, "the slow axis decelerates too")
        XCTAssertEqual(v.y, 2.0, accuracy: 1e-9)
        XCTAssertLessThan(0.05 * 0.05, LoomTouchReleaseDecision.decelerateThresholdSquared,
                          "non-vacuity: alone, x would have stopped — which is what the old test asserted")
    }

    func test_belowThreshold_stopsAndZeroesEverything() {
        var d = LoomTouchReleaseDecision()
        d.beginGesture()
        d.note(recognizerVelocity: recognizer(0.1), translation: CGPoint(x: 0, y: -4))
        d.note(recognizerVelocity: recognizer(0.1), translation: CGPoint(x: 0, y: -6))
        let out = d.release(recognizerVelocity: recognizer(0.1), at: 0)

        XCTAssertEqual(out, .stop)
        XCTAssertEqual(d.latest, .zero)
        XCTAssertEqual(d.previous, .zero)
    }

    func test_exactlyZeroRecognizerVelocityAtRelease_zeroesTheStoredSample() {
        var d = LoomTouchReleaseDecision()
        d.beginGesture()
        d.note(recognizerVelocity: recognizer(3.0), translation: CGPoint(x: 0, y: -12))
        d.note(recognizerVelocity: recognizer(3.0), translation: CGPoint(x: 0, y: -40))
        let out = d.release(recognizerVelocity: .zero, at: 0)

        XCTAssertEqual(out, .stop)
        XCTAssertEqual(d.latest, .zero)
    }

    func test_beginGesture_clearsBothPairs() {
        var d = LoomTouchReleaseDecision()
        d.beginGesture()
        d.note(recognizerVelocity: recognizer(3.0), translation: CGPoint(x: 0, y: -12))
        d.note(recognizerVelocity: recognizer(3.0), translation: CGPoint(x: 0, y: -40))
        XCTAssertNotEqual(d.previous, .zero)

        d.beginGesture()
        XCTAssertEqual(d.latest, .zero)
        XCTAssertEqual(d.previous, .zero)
    }

    func test_noteConvertsPointsPerSecondToPointsPerMillisecond_andNegates() {
        var d = LoomTouchReleaseDecision()
        d.beginGesture()
        d.note(recognizerVelocity: CGPoint(x: 500, y: -3000), translation: .zero)
        XCTAssertEqual(d.latest.x, -0.5, accuracy: 1e-12)
        XCTAssertEqual(d.latest.y, 3.0, accuracy: 1e-12)
    }
}

extension TouchReleaseDecisionTests {

    @discardableResult
    private func flick(_ d: inout LoomTouchReleaseDecision, v: CGFloat, distance: CGFloat,
                       frames: Int = 4, at t: TimeInterval,
                       touchDownAt touchDown: TimeInterval? = nil) -> LoomTouchReleaseDecision.Outcome {
        d.beginTouchTracking(at: touchDown ?? t)
        d.beginGesture()
        for i in 1...frames {
            let travelled = -distance * CGFloat(i) / CGFloat(frames)
            d.note(recognizerVelocity: CGPoint(x: 0, y: -v * 1000),
                   translation: CGPoint(x: 0, y: travelled))
        }
        return d.release(recognizerVelocity: CGPoint(x: 0, y: -v * 1000), at: t)
    }

    private func scale(_ outcome: LoomTouchReleaseDecision.Outcome) -> CGFloat? {
        if case let .decelerate(_, vScale) = outcome { return vScale }
        return nil
    }

    func test_firstFastFlick_hasNoMultiplier() throws {
        var d = LoomTouchReleaseDecision()
        let out = flick(&d, v: 3.0, distance: 300, at: 0)
        XCTAssertEqual(try XCTUnwrap(scale(out)), 1.0, accuracy: 1e-9,
                       "growth needs count >= 3 (0x179d8cc)")
        XCTAssertEqual(d.streakCount, 1)
    }

    func test_fourthConsecutiveFastFlick_multipliesTheDeceleration() throws {
        var d = LoomTouchReleaseDecision()
        for i in 0..<3 { flick(&d, v: 3.0, distance: 300, at: TimeInterval(i) * 0.4) }
        XCTAssertEqual(d.streakCount, 3)

        let out = flick(&d, v: 3.0, distance: 300, at: 1.2)
        XCTAssertEqual(try XCTUnwrap(scale(out)), 1.9, accuracy: 1e-6)
    }

    func test_multiplierGrowsWithStreakLengthAndDragDistance() throws {
        var d = LoomTouchReleaseDecision()
        for i in 0..<5 { flick(&d, v: 3.0, distance: 120, at: TimeInterval(i) * 0.4) }
        XCTAssertEqual(d.streakCount, 5)

        let before = d.multiplier
        let out = flick(&d, v: 3.0, distance: 120, at: 2.0)
        XCTAssertEqual(try XCTUnwrap(scale(out)), before + 2.0 * 0.5, accuracy: 1e-6)
    }

    func test_multiplierIsCappedAt16() {
        var d = LoomTouchReleaseDecision()
        for i in 0..<40 { flick(&d, v: 3.0, distance: 400, at: TimeInterval(i) * 0.4) }
        XCTAssertEqual(d.multiplier, 16.0, accuracy: 1e-9, "0x179d940")
    }

    func test_aPauseLongerThanOneSecondExpiresTheStreak() throws {
        var d = LoomTouchReleaseDecision()
        for i in 0..<4 { flick(&d, v: 3.0, distance: 300, at: TimeInterval(i) * 0.4) }
        XCTAssertGreaterThan(d.multiplier, 1.0)

        let out = flick(&d, v: 3.0, distance: 300, at: 2.5, touchDownAt: 2.4)
        XCTAssertEqual(try XCTUnwrap(scale(out)), 1.0, accuracy: 1e-9,
                       "0x17b1488 — one second since you last let go")
        XCTAssertEqual(d.streakCount, 1, "the expiry reset the count before this flick counted itself")
    }

    func test_aPauseShorterThanOneSecondKeepsTheStreak() throws {
        var d = LoomTouchReleaseDecision()
        for i in 0..<4 { flick(&d, v: 3.0, distance: 300, at: TimeInterval(i) * 0.4) }
        let carried = d.multiplier

        let out = flick(&d, v: 3.0, distance: 300, at: 2.0, touchDownAt: 1.9)
        XCTAssertGreaterThan(try XCTUnwrap(scale(out)), carried,
                             "the streak compounds from the carried multiplier")
    }

    func test_aSlowReleaseBreaksTheStreak() {
        var d = LoomTouchReleaseDecision()
        for i in 0..<4 { flick(&d, v: 3.0, distance: 300, at: TimeInterval(i) * 0.4) }
        XCTAssertGreaterThan(d.multiplier, 1.0)

        flick(&d, v: 0.3, distance: 40, at: 1.6)
        XCTAssertEqual(d.streakCount, 0, "0x179fc7c")
        XCTAssertEqual(d.multiplier, 1.0, accuracy: 1e-9)
    }

    func test_aDirectionReversalMidDragBreaksTheStreak() {
        var d = LoomTouchReleaseDecision()
        for i in 0..<4 { flick(&d, v: 3.0, distance: 300, at: TimeInterval(i) * 0.4) }
        XCTAssertGreaterThan(d.multiplier, 1.0)

        d.beginTouchTracking(at: 1.6)
        d.beginGesture()
        d.note(recognizerVelocity: CGPoint(x: 0, y: -3000), translation: CGPoint(x: 0, y: -100))
        d.note(recognizerVelocity: CGPoint(x: 0, y: 3000), translation: CGPoint(x: 0, y: -40))
        XCTAssertEqual(d.streakCount, 0, "0x179d5ec — bit 11 holds the vertical sign")
        XCTAssertEqual(d.multiplier, 1.0, accuracy: 1e-9)
    }

    func test_slowingBelowThirteenHundredthsMidDragBreaksTheStreak() {
        var d = LoomTouchReleaseDecision()
        for i in 0..<4 { flick(&d, v: 3.0, distance: 300, at: TimeInterval(i) * 0.4) }

        d.beginTouchTracking(at: 1.6)
        d.beginGesture()
        d.note(recognizerVelocity: CGPoint(x: 0, y: -3000), translation: CGPoint(x: 0, y: -100))
        d.note(recognizerVelocity: CGPoint(x: 0, y: -100), translation: CGPoint(x: 0, y: -102))
        XCTAssertEqual(d.streakCount, 0, "|v|² = 0.01 < 0.0169 (0x179d61c)")
        XCTAssertEqual(d.multiplier, 1.0, accuracy: 1e-9)
    }

    func test_theIntegratorReachingSpringOrSettleResetsTheStreak() {
        var d = LoomTouchReleaseDecision()
        for i in 0..<4 { flick(&d, v: 3.0, distance: 300, at: TimeInterval(i) * 0.4) }
        XCTAssertGreaterThan(d.multiplier, 1.0)

        d.resetStreakAfterDeceleration()
        XCTAssertEqual(d.multiplier, 1.0, accuracy: 1e-9)
        XCTAssertEqual(d.streakCount, 0)
    }

    func test_aStoppedReleaseResetsTheStreak() {
        var d = LoomTouchReleaseDecision()
        for i in 0..<4 { flick(&d, v: 3.0, distance: 300, at: TimeInterval(i) * 0.4) }

        let out = flick(&d, v: 0.1, distance: 5, at: 1.6)
        XCTAssertEqual(out, .stop)
        XCTAssertEqual(d.multiplier, 1.0, accuracy: 1e-9)
        XCTAssertEqual(d.streakCount, 0)
    }

    func test_distanceTermIsClampedAtNinetyPercent() throws {
        var d = LoomTouchReleaseDecision()
        for i in 0..<3 { flick(&d, v: 3.0, distance: 400, at: TimeInterval(i) * 0.4) }
        let out = flick(&d, v: 3.0, distance: 400, at: 1.2)
        XCTAssertEqual(try XCTUnwrap(scale(out)), 1.0 + 1.0 * 0.9, accuracy: 1e-6, "0x179d924")
    }
}
#endif
