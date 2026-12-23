@testable import LoomDesktop
import XCTest

final class ClockTests: XCTestCase {
    func testDelayStartsAtTheCallAfterAnIdlePeriod() {
        let clock = Clock()
        var uptime = 100.0, fired = false
        clock.uptime = { uptime }
        clock.advance(to: 1)
        uptime += 2
        clock.schedule(0.5) { fired = true }
        clock.advance(to: 3)
        XCTAssertFalse(fired)
        clock.advance(to: 3.5)
        XCTAssertTrue(fired)
    }

    func testTheClockMovesInSmallSteps() throws {
        let clock = Clock()
        let steps = (0..<10).map { _ -> Double in
            let start = clock.uptime()
            var next = start
            while next == start { next = clock.uptime() }
            return next - start
        }
        XCTAssertLessThan(try XCTUnwrap(steps.min()), 0.002)
    }

    func testRepeatingTimerKeepsItsRhythmAtSixtyFramesPerSecond() {
        let clock = Clock()
        clock.uptime = { 0 }
        clock.advance(to: 0)
        var fast = 0, medium = 0, tenth = 0, slow = 0
        let cancels = [
            clock.timer(.every, 0.01) { fast += 1 },
            clock.timer(.every, 0.04) { medium += 1 },
            clock.timer(.every, 0.1) { tenth += 1 },
            clock.timer(.every, 0.42) { slow += 1 },
        ]
        for frame in 1...(60 * 10) { clock.advance(to: Double(frame) / 60) }
        XCTAssertEqual(fast, 1000)
        XCTAssertEqual(medium, 250)
        XCTAssertEqual(tenth, 100)
        for frame in (60 * 10 + 1)...(60 * 42) { clock.advance(to: Double(frame) / 60) }
        XCTAssertEqual(slow, 100)
        cancels.forEach { $0() }
        let stoppedFast = fast
        clock.advance(to: 43)
        XCTAssertEqual(fast, stoppedFast)
    }
}
