import XCTest
@testable import LoomCore

final class RowKeyQueuesTests: XCTestCase {
    func testGrowthAfterPoppingDuplicateKeysPreservesFIFOAndRemainingOrder() {
        var queue = RowKeyQueues<Int>(capacity: 1)
        queue.append(.int(7), 0)
        queue.append(.int(7), 1)
        XCTAssertEqual(queue.popFirst(.int(7)), 0)
        for i in 2..<200 { queue.append(.int(i), i) }
        XCTAssertEqual(queue.popFirst(.int(7)), 1)
        XCTAssertEqual(queue.popFirst(.int(7)), 7)
        XCTAssertNil(queue.popFirst(.int(7)))
        var remaining: [Int] = []
        queue.forEachRemaining { remaining.append($0) }
        XCTAssertEqual(remaining, (2..<200).filter { $0 != 7 })
    }
}
