import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class ContextualListKeysTests: XCTestCase {
    func testHostPatchFindsAKeyAfterItsStateDependencyChanges() throws {
        let doc = try LoomCompiler.compile("""
        state scope = "draft/"
        state rows = [["id": "one", "label": "First"], ["id": "two", "label": "Second"]]
        ScrollView {
            List {
                for row in rows key scope + row.id {
                    Text(row.label).id(row.id)
                }
            }
        }
        """)
        let runtime = LoomRuntime(document: doc, trust: .app)
        XCTAssertTrue(runtime.applyListOps("rows", [.patch(key: .string("draft/one"), fields: ["label": .string("Reviewed")])]))
        _ = runtime.flush()
        runtime.set("scope", .string("published/"))
        _ = runtime.flush()
        XCTAssertFalse(runtime.applyListOps("rows", [.patch(key: .string("draft/two"), fields: ["label": .string("Wrong")])]))
        XCTAssertTrue(runtime.applyListOps("rows", [.patch(key: .string("published/two"), fields: ["label": .string("Published")])]))
        XCTAssertEqual(runtime.value(of: "rows")?.asList, [
            .record(["id": .string("one"), "label": .string("Reviewed")]),
            .record(["id": .string("two"), "label": .string("Published")]),
        ])
    }

    func testHostPatchFindsTheCurrentPositionAfterEarlierMove() throws {
        let doc = try LoomCompiler.compile("""
        state rows = [["id": "one", "label": "First"], ["id": "two", "label": "Second"]]
        ScrollView {
            List {
                for row, position in rows key position {
                    Text(row.label).id(row.id)
                }
            }
        }
        """)
        let runtime = LoomRuntime(document: doc, trust: .app)
        XCTAssertTrue(runtime.applyListOps("rows", [
            .move(key: .int(0), to: 1),
            .patch(key: .int(0), fields: ["label": .string("Now first")]),
        ]))
        XCTAssertEqual(runtime.value(of: "rows")?.asList, [
            .record(["id": .string("two"), "label": .string("Now first")]),
            .record(["id": .string("one"), "label": .string("First")]),
        ])
    }
}
