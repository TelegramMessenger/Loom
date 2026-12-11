import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class ProjectionShiftTests: XCTestCase {
    func testMixedHostEditsKeepProjectedKeysInTheirExpectedOrder() throws {
        let source = ["filter(rows, r => r.visible)", "sortBy(rows, r => r.rank)"]
        for (index, expression) in source.enumerated() {
            let document = try LoomCompiler.compile("""
                state rows = []
                ScrollView { List { for row in \(expression) key row.id { Text(row.id) } } }
                """)
            func row(_ id: Int) -> Value {
                .record(["id": .int(id), "visible": .bool(id % 3 != 0), "rank": .int(id % 11)])
            }
            var records = (0..<800).map(row)
            let runtime = LoomRuntime(document: document, initialState: ["rows": .list(records)], trust: .app)
            _ = runtime.flush()
            var loop: Element?
            runtime.root.forEachDescendant { if $0.kind == .forEach { loop = $0 } }
            let list = try XCTUnwrap(loop)
            func verify() {
                let expected = index == 0 ? records.filter { item in
                    guard case let .record(record) = item else { return false }
                    return record["visible"]?.isTruthy == true
                } : records.sorted { lhs, rhs in
                    guard case let .record(left) = lhs, case let .record(right) = rhs else { return false }
                    return (left["rank"]?.asInt ?? 0) < (right["rank"]?.asInt ?? 0)
                }
                let projected = runtime.rowTextSources(list, range: 0..<list.rowCount)?.rows.map { $0[$0.count - 2] }
                XCTAssertEqual(projected, expected)
            }
            XCTAssertTrue(runtime.applyListOps("rows", [.insert(at: 800, record: row(801))]))
            records.append(row(801))
            _ = runtime.flush()
            verify()
            let mixed: [LoomListOp] = [
                .remove(key: .int(801), at: 800), .insert(at: 786, record: row(802)),
                .move(key: .int(0), to: 600, from: 0), .move(key: .int(799), to: 2),
            ]
            XCTAssertTrue(runtime.applyListOps("rows", mixed))
            records.removeLast()
            records.insert(row(802), at: 786)
            records.insert(records.removeFirst(), at: 600)
            records.insert(records.removeLast(), at: 2)
            _ = runtime.flush()
            verify()
        }
    }
}
