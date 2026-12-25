@testable import LoomCore
import XCTest

final class ScrollFlingTests: XCTestCase {
    private func flick(dx: Double = 0, dy: Double = 0, rate: Double = 125, moves: Int = 12, rest: Double? = nil) -> (fling: LoomScrollFling, lifted: Double) {
        var fling = LoomScrollFling(), now = 10.0
        for _ in 0 ..< moves {
            now += 1 / rate
            fling.track(dx: dx / rate, dy: dy / rate, at: now)
        }
        now += rest ?? 1 / rate
        fling.lift(at: now, scale: 1)
        return (fling, now)
    }

    private func glide(_ flicked: (fling: LoomScrollFling, lifted: Double), rate: Double = 60) -> (dx: Double, dy: Double, time: Double, steps: [Double]) {
        var fling = flicked.fling, now = flicked.lifted, way = (0.0, 0.0), steps: [Double] = []
        while let (dx, dy) = fling.step(at: now + 1 / rate) {
            now += 1 / rate
            way = (way.0 + dx, way.1 + dy)
            steps.append(hypot(dx, dy))
        }
        return (way.0, way.1, now - flicked.lifted, steps)
    }

    func testAFlickRunsAsFarAsOnTheMacAtAnyRate() {
        for speed in [500.0, 1000, 3000, 8000] {
            let way = 1000 * pow(speed / 4000, 4.0 / 3)
            for (moves, frames) in [(125.0, 60.0), (125, 144), (240, 60)] {
                let run = glide(flick(dy: -speed, rate: moves), rate: frames)
                XCTAssertEqual(run.dy, -way, accuracy: 1.5, "\(speed) pt/s, \(moves) moves and \(frames) frames a second")
                XCTAssertEqual(run.dx, 0, accuracy: 1e-9)
                XCTAssertEqual(run.time, pow(way / 1000, 0.25), accuracy: 1.1 / frames)
            }
        }
    }

    func testAFlickSlowsDownToItsEnd() {
        let steps = glide(flick(dy: 4000)).steps
        XCTAssertGreaterThan(steps[0], 50)
        XCTAssertTrue(zip(steps, steps.dropFirst()).allSatisfy { $1 <= $0 + 1 })
        XCTAssertLessThanOrEqual(steps[steps.count - 2], 1)
    }

    func testAFlickAcrossKeepsItsDirection() {
        let run = glide(flick(dx: 1800, dy: -2400))
        XCTAssertEqual(run.dx, 0.6 * 1000 * pow(0.75, 4.0 / 3), accuracy: 1)
        XCTAssertEqual(run.dy, -0.8 * 1000 * pow(0.75, 4.0 / 3), accuracy: 1)
    }

    func testFingersThatRestOrMoveOnceDoNotFling() {
        XCTAssertFalse(flick(dy: 2000, rest: 0.06).fling.isMoving)
        XCTAssertTrue(flick(dy: 2000, rest: 0.04).fling.isMoving)
        XCTAssertFalse(flick(dy: 2000, moves: 1).fling.isMoving)
        XCTAssertFalse(flick().fling.isMoving)
        XCTAssertEqual(flick(dy: 2000).fling.velocity(at: 11).y, 0)
    }

    func testOnlyTheLastTenthOfASecondCounts() {
        var fling = LoomScrollFling(), now = 0.0
        for speed in [-6000.0, 1000] {
            for _ in 0 ..< 13 {
                now += 0.01
                fling.track(dx: 0, dy: speed / 100, at: now)
            }
        }
        XCTAssertEqual(fling.velocity(at: now + 0.01).y, 1000, accuracy: 1)
        fling.track(dx: 0, dy: -5, at: now + 1)
        fling.track(dx: 0, dy: -5, at: now + 1.01)
        XCTAssertEqual(fling.velocity(at: now + 1.02).y, -500, accuracy: 1)
    }

    func testTheNextTouchAndAStopEndTheFling() {
        var touched = flick(dy: 2000)
        XCTAssertNotNil(touched.fling.step(at: touched.lifted + 0.02))
        touched.fling.track(dx: 0, dy: -4, at: touched.lifted + 0.03)
        XCTAssertNil(touched.fling.step(at: touched.lifted + 0.04))
        var stopped = flick(dy: 2000)
        stopped.fling.stop()
        XCTAssertFalse(stopped.fling.isMoving)
        XCTAssertNil(stopped.fling.step(at: stopped.lifted + 0.02))
        stopped.fling.lift(at: stopped.lifted + 0.02, scale: 1)
        XCTAssertFalse(stopped.fling.isMoving)
    }

    func testAFrameThatComesLateLandsAtTheEnd() throws {
        var (fling, lifted) = flick(dy: 4000)
        XCTAssertEqual(try XCTUnwrap(fling.step(at: lifted + 5)).dy, 1000, accuracy: 1.5)
        XCTAssertFalse(fling.isMoving)
    }
}
