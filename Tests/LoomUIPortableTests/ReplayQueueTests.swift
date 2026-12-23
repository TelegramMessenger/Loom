@testable import LoomUI
import XCTest

final class ReplayQueueTests: XCTestCase {
    func testDueWorkRunsInTimeOrderAndEqualTimesKeepTheirOrder() {
        let queue = ReplayQueue()
        var ran: [String] = []
        queue.begin()
        queue.schedule(at: 0.3) { ran.append("late") }
        queue.schedule(at: 0.1) { ran.append("first") }
        queue.schedule(at: 0.1) { ran.append("second") }
        queue.schedule(after: 0.2) { ran.append("third") }
        queue.advance(to: 0.05)
        XCTAssertEqual(ran, [])
        queue.advance(to: 0.2)
        XCTAssertEqual(ran, ["first", "second", "third"])
        XCTAssertEqual(queue.time, 0.2)
        queue.advance(to: 1)
        XCTAssertEqual(ran, ["first", "second", "third", "late"])
    }

    func testWorkCanScheduleMoreWorkForTheSameFrame() {
        let queue = ReplayQueue()
        var ran: [Double] = []
        func step(_ due: Double) {
            queue.schedule(at: due) {
                ran.append(due)
                step(due + 1)
            }
        }
        queue.begin()
        step(1)
        queue.advance(to: 3.5)
        XCTAssertEqual(ran, [1, 2, 3])
        queue.schedule(after: 0.5) { ran.append(-1) }
        queue.advance(to: 4)
        XCTAssertEqual(ran, [1, 2, 3, 4, -1])
    }

    func testANewReplayForgetsTheOldOne() {
        let queue = ReplayQueue()
        var ran = 0
        XCTAssertNil(queue.time)
        queue.begin()
        queue.schedule(at: 1) { ran += 1 }
        queue.end()
        XCTAssertNil(queue.time)
        queue.schedule(at: 1) { ran += 1 }
        queue.begin()
        XCTAssertEqual(queue.time, 0)
        queue.advance(to: 2)
        XCTAssertEqual(ran, 0)
    }
}
