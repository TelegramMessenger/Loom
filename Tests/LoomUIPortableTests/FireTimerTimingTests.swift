import XCTest
@testable import LoomUI

final class FireTimerTimingTests: XCTestCase {
    func testGeometryAndAnglesMatchTheHostDrawing() {
        let geometry = FireTimerGeometry.make(CGSize(width: 50, height: 30), lineWidth: 2)
        XCTAssertEqual(geometry.side, 49)
        XCTAssertEqual(geometry.origin, CGPoint(x: 1, y: -10))
        XCTAssertEqual(geometry.radius, 20.5)
        XCTAssertEqual(geometry.center, CGPoint(x: 24.5, y: 24.5))
        let head = geometry.head(.pi / 2)
        XCTAssertEqual(head.x, 24.5, accuracy: 0.000001)
        XCTAssertEqual(head.y, 45, accuracy: 0.000001)
        XCTAssertEqual(FireTimerTiming.share(8, timeout: 10), 0.8, accuracy: 0.000001)
        XCTAssertEqual(FireTimerTiming.share(11, timeout: 10), 0.99, accuracy: 0.000001)
        XCTAssertEqual(FireTimerTiming.angle(1), -.pi / 2, accuracy: 0.000001)
        XCTAssertEqual(FireTimerTiming.longitude(0), -.pi / 3, accuracy: 0.000001)
    }

    func testCountdownPausesAndResumesWithoutMovingTheDeadline() {
        var countdown = FireTimerCountdown()
        countdown.retime(paused: false, at: 10)
        XCTAssertEqual(countdown.remaining(deadline: 30, timeout: 20, at: 15), 15)
        countdown.setPaused(true, at: 15)
        XCTAssertEqual(countdown.remaining(deadline: 30, timeout: 20, at: 25), 15)
        countdown.setPaused(false, at: 25)
        XCTAssertEqual(countdown.remaining(deadline: 30, timeout: 20, at: 30), 10)
        countdown.retime(paused: true, at: 30)
        XCTAssertEqual(countdown.remaining(deadline: 50, timeout: 20, at: 40), 20)
    }

    func testPaceWaitsThroughTheInitialHoldAndThenFollowsPixels() {
        XCTAssertNil(FireTimerPace.delay(remaining: 0, timeout: 10, radius: 20, scale: 2, wall: 0, colorCount: 1, perSecondStep: 0))
        XCTAssertEqual(FireTimerPace.delay(remaining: 10, timeout: 10, radius: 20, scale: 2, wall: 0, colorCount: 1, perSecondStep: 0) ?? 0, 0.1, accuracy: 0.000001)
        XCTAssertEqual(FireTimerPace.delay(remaining: 8, timeout: 10, radius: 20, scale: 2, wall: 0, colorCount: 1, perSecondStep: 0) ?? 0, 0.5 / (8 * .pi), accuracy: 0.000001)
    }

    func testPaceAlignsColorStepsToWholeSeconds() {
        let delay = FireTimerPace.delay(remaining: 100, timeout: 100, radius: 20, scale: 2, wall: 4.25, colorCount: 2, perSecondStep: 2)
        XCTAssertEqual(delay ?? 0, 0.751, accuracy: 0.000001)
    }

    func testWakeSchedulingSeparatesHalfAndPausedTimeout() {
        XCTAssertEqual(FireTimerWake.due(now: 10, deadline: 30, timeout: 20, remaining: 15, hasEvents: true, halfSent: false, timeoutSent: false, paused: false) ?? 0, 20, accuracy: 0.000001)
        XCTAssertEqual(FireTimerWake.due(now: 21, deadline: 30, timeout: 20, remaining: 15, hasEvents: true, halfSent: true, timeoutSent: false, paused: false) ?? 0, 36, accuracy: 0.000001)
        XCTAssertNil(FireTimerWake.due(now: 21, deadline: 30, timeout: 20, remaining: 15, hasEvents: true, halfSent: true, timeoutSent: false, paused: true))
        XCTAssertNil(FireTimerWake.due(now: 21, deadline: 30, timeout: 20, remaining: 15, hasEvents: false, halfSent: false, timeoutSent: false, paused: false))
    }

    func testWakeEventsUseTheSameThresholdsAsTheHost() {
        let initial = FireTimerWake.events(now: 19.998, deadline: 30, timeout: 20, remaining: 10, hasEvents: true, halfSent: false, timeoutSent: false, paused: false)
        XCTAssertFalse(initial.half)
        XCTAssertFalse(initial.timeout)
        let half = FireTimerWake.events(now: 20, deadline: 30, timeout: 20, remaining: 10, hasEvents: true, halfSent: false, timeoutSent: false, paused: false)
        XCTAssertTrue(half.half)
        let timeout = FireTimerWake.events(now: 30, deadline: 30, timeout: 20, remaining: 0.001, hasEvents: true, halfSent: true, timeoutSent: false, paused: false)
        XCTAssertTrue(timeout.timeout)
        let paused = FireTimerWake.events(now: 30, deadline: 30, timeout: 20, remaining: 0, hasEvents: true, halfSent: true, timeoutSent: false, paused: true)
        XCTAssertFalse(paused.timeout)
    }

    func testInfiniteDeadlineStaysAtTheFullTimeout() {
        let countdown = FireTimerCountdown()
        XCTAssertEqual(countdown.remaining(deadline: .infinity, timeout: 7, at: 100), 7)
    }
}
