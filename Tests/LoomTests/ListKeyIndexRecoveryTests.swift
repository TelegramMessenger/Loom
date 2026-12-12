import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class ListKeyIndexRecoveryTests: XCTestCase {
    func testRekeyingAcrossIntactBlocksRepairsExactPositions() {
        let size = ChunkedKeyIndex.blockSize
        var keys = (0..<(2 * size + 1)).map { Value.string("item-\($0)") }
        let index = ChunkedKeyIndex(keys)
        let removed = keys[size]
        index.replace(at: size, with: keys[2 * size])
        XCTAssertTrue(index.hasDuplicates)
        XCTAssertNil(index.index(of: keys[0]))
        keys[size] = keys[2 * size]
        keys[2 * size] = .string("replacement")
        index.replace(at: 2 * size, with: keys[2 * size])
        XCTAssertFalse(index.hasDuplicates)
        XCTAssertNil(index.index(of: removed))
        for (position, key) in keys.enumerated() {
            XCTAssertEqual(index.index(of: key), position)
        }
    }

    func testLookupAfterSplittingAndShiftingOneBlock() {
        let size = ChunkedKeyIndex.blockSize
        var keys = (0..<(size + 1)).map(Value.int)
        let index = ChunkedKeyIndex(keys)
        for i in 0..<size {
            let key = Value.int(-i - 1)
            index.insert(key, at: size + i)
            keys.insert(key, at: size + i)
        }
        XCTAssertEqual(index.index(of: .int(-size)), 2 * size - 1)
        index.remove(at: 0)
        keys.removeFirst()
        XCTAssertEqual(index.index(of: .int(size - 1)), size - 2)
        index.move(from: 2 * size - 1, to: 1)
        let moved = keys.removeLast()
        keys.insert(moved, at: 1)
        for (position, key) in keys.enumerated() {
            XCTAssertEqual(index.index(of: key), position)
        }
    }

    func testRepairsTheIndexAfterMoreThanOneDuplicateSetDisappears() {
        var keys = (0..<2000).map(Value.int)
        keys.insert(.int(1800), at: 20)
        keys.insert(.int(1), at: 1600)
        let index = ChunkedKeyIndex(keys)
        XCTAssertTrue(index.hasDuplicates)
        index.remove(at: 20)
        keys.remove(at: 20)
        XCTAssertTrue(index.hasDuplicates)
        index.replace(at: 1599, with: .int(9000))
        keys[1599] = .int(9000)
        XCTAssertFalse(index.hasDuplicates)
        for (position, key) in keys.enumerated() {
            XCTAssertEqual(index.index(of: key), position)
        }
        XCTAssertNil(index.index(of: .int(9999)))
    }

    func testHostEditsKeepWorkingAfterRemovingATemporaryDuplicate() throws {
        let document = try LoomCompiler.compile("""
            state rows = []
            ScrollView { List { for row in rows key row.id { Text(row.revision) } } }
            """)
        func row(_ id: Int, _ revision: Int = 0) -> Value {
            .record(["id": .int(id), "revision": .int(revision)])
        }
        var rows = (0..<800).map { row($0) }
        rows.insert(row(40), at: 40)
        let runtime = LoomRuntime(document: document, initialState: ["rows": .list(rows)], trust: .app)
        XCTAssertTrue(runtime.applyListOps("rows", [.patch(key: .int(799), fields: ["revision": .int(1)])]))
        _ = runtime.flush()
        XCTAssertTrue(runtime.applyListOps("rows", [.remove(key: .int(40), at: 40)]))
        XCTAssertTrue(runtime.applyListOps("rows", [.patch(key: .int(40), fields: ["revision": .int(2)])]))
        XCTAssertTrue(runtime.applyListOps("rows", [.patch(key: .int(799), fields: ["revision": .int(3)])]))
        _ = runtime.flush()
        let expected = (0..<800).map { row($0, $0 == 40 ? 2 : ($0 == 799 ? 3 : 0)) }
        XCTAssertEqual(runtime.value(of: "rows"), .list(expected))
    }
}
