import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class ListKeyIndexRecoveryTests: XCTestCase {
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
