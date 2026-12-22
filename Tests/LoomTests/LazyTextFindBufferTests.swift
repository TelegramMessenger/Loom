import Foundation
import LoomCore
import XCTest

final class LazyTextFindBufferTests: XCTestCase {
    func testEmptyQueryCompletesImmediately() {
        let buffer = LoomLazyTextFindBuffer(totalRows: 10, emptyQuery: true)
        XCTAssertEqual(buffer.status, .complete)
        XCTAssertEqual(buffer.processedRows, 0)
        XCTAssertEqual(buffer.totalRows, 10)
    }

    func testBatchRowClampingAndCompletion() {
        var buffer = LoomLazyTextFindBuffer(totalRows: 100, emptyQuery: false)
        XCTAssertEqual(buffer.batchEnd(maximumRows: 0), 1)
        XCTAssertEqual(buffer.batchEnd(maximumRows: 8), 8)
        XCTAssertEqual(buffer.batchEnd(maximumRows: 200), 64)

        var small = LoomLazyTextFindBuffer(totalRows: 2, emptyQuery: false)
        XCTAssertEqual(small.advanceRow(), 0)
        XCTAssertEqual(small.append(key: .string("a"), row: 0, path: [1, 0], location: 2, length: 4, text: "loom"), 0)
        small.finishBatchIfComplete()
        XCTAssertEqual(small.status, .searching)
        XCTAssertEqual(small.advanceRow(), 1)
        small.finishBatchIfComplete()
        XCTAssertEqual(small.status, .complete)
        XCTAssertEqual(small.matchIndex(key: .string("a"), path: [1, 0], location: 2, length: 4, text: "loom"), 0)
        XCTAssertNil(small.matchIndex(key: .string("a"), path: [1, 0], location: 2, length: 4, text: "other"))
    }

    func testGlyphAndOmittedBudgetsAndCancellation() {
        var exhausted = LoomLazyTextFindBuffer(totalRows: 2, emptyQuery: false, glyphBudget: 0)
        XCTAssertFalse(exhausted.canScanNextRow)
        exhausted.markOmittedAndIncomplete()
        XCTAssertTrue(exhausted.omitted)
        XCTAssertEqual(exhausted.status, .incomplete)

        var partial = LoomLazyTextFindBuffer(totalRows: 1, emptyQuery: false)
        _ = partial.advanceRow()
        _ = partial.append(key: .int(1), row: 0, path: [], location: 0, length: 2, text: "hi")
        partial.markOmitted()
        partial.finishBatchIfComplete()
        XCTAssertEqual(partial.status, .incomplete)

        partial.cancel()
        XCTAssertEqual(partial.status, .cancelled)
        XCTAssertNil(partial.record(at: 0))

        partial.invalidate()
        XCTAssertEqual(partial.status, .invalidated)
    }
}
