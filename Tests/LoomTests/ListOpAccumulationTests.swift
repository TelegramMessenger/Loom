import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class ListOpAccumulationTests: XCTestCase {
    func testHostUpdatesAndStructuralOperationsShareOneFlush() throws {
        let document = try LoomCompiler.compile("""
            state rows = [["id": 1, "title": "one"], ["id": 2, "title": "two"], ["id": 3, "title": "three"]]
            VStack { for row in rows key row.id { Text(row.title) } }
            """)
        let runtime = LoomRuntime(document: document, trust: .app)
        _ = runtime.flush()
        for i in 0..<384 {
            XCTAssertTrue(runtime.applyListOps("rows", [.patch(key: .int(1), fields: ["title": .string("one \(i)")], at: 0)]))
        }
        XCTAssertTrue(runtime.applyListOps("rows", [.move(key: .int(1), to: 2, from: 0)]))
        XCTAssertTrue(runtime.applyListOps("rows", [.remove(key: .int(2), at: 0)]))
        XCTAssertTrue(runtime.applyListOps("rows", [.insert(at: 0, record: .record(["id": .int(4), "title": .string("four")]))]))
        XCTAssertTrue(runtime.applyListOps("rows", [.patch(key: .int(1), fields: ["title": .string("finished")], at: 2)]))
        _ = runtime.flush()
        var displayed: [String] = []
        runtime.root.forEachDescendant { if $0.kind == .text { displayed.append($0.style.text) } }
        XCTAssertEqual(displayed, ["four", "three", "finished"])
    }
}
