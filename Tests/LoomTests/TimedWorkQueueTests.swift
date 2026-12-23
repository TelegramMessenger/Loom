import LoomCoreAnimation
import XCTest

final class TimedWorkQueueTests: XCTestCase {
    func testAppendedWorkKeepsItsOrderAndDueTime() {
        var queue = LoomTimedWorkQueue<Int>()
        queue.append(1, due: 20)
        queue.append(2, due: 10)
        XCTAssertEqual(queue.items.map(\.work), [1, 2])
        XCTAssertEqual(queue.items.map(\.due), [20, 10])
    }

    func testTakeDueRemovesOnlyDueWorkInOrder() {
        var queue = LoomTimedWorkQueue<Int>()
        queue.append(1, due: 5)
        queue.append(2, due: 15)
        queue.append(3, due: 10)
        XCTAssertEqual(queue.takeDue(at: 9), [1])
        XCTAssertEqual(queue.takeDue(at: 10), [3])
        XCTAssertEqual(queue.items.map(\.work), [2])
        XCTAssertEqual(queue.takeDue(at: 15), [2])
        XCTAssertTrue(queue.isEmpty)
        XCTAssertEqual(queue.takeDue(at: 100), [])
    }

    func testInsertPlacesTheWorkBeforeLaterItems() {
        var queue = LoomTimedWorkQueue<Int>()
        queue.append(1, due: 5)
        queue.append(2, due: 20)
        queue.insert(3, at: 10)
        XCTAssertEqual(queue.items.map(\.work), [1, 3, 2])
        queue.insert(4, at: 5)
        XCTAssertEqual(queue.items.map(\.work), [1, 4, 3, 2])
        queue.insert(5, at: 30)
        XCTAssertEqual(queue.items.map(\.work), [1, 4, 3, 2, 5])
    }

    func testRemoveAllReturnsAndClearsTheQueue() {
        var queue = LoomTimedWorkQueue<Int>()
        queue.append(1, due: 5)
        queue.append(2, due: 10)
        XCTAssertEqual(queue.removeAll().map(\.work), [1, 2])
        XCTAssertTrue(queue.isEmpty)
        XCTAssertEqual(queue.removeAll().map(\.work), [])
    }
}
