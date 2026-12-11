import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class RecordMergeShapeTests: XCTestCase {
    func testOverlappingPatchesKeepTheBaseShapeAndReplaceAllSuppliedFields() throws {
        let document = try LoomCompiler.compile("""
            state output = nil
            on merge(base, patch) { output = mergeRecord(base, patch) }
            Text("")
            """)
        let runtime = LoomRuntime(document: document, trust: .app)
        let fields = Dictionary(uniqueKeysWithValues: (0..<256).map { ("field\($0)", Value.int($0)) })
        let base = LoomRecord(fields)
        let patch = ["field2": Value.null, "field30": .string("updated"), "field99": .int(-1)]
        XCTAssertTrue(runtime.handle("merge", [.record(base), .record(patch)]))
        guard case let .record(output)? = runtime.value(of: "output") else { return XCTFail("Expected a record") }
        XCTAssertTrue(output.shape === base.shape)
        XCTAssertEqual(output, LoomRecord(fields.merging(patch) { _, rhs in rhs }))
        XCTAssertTrue(runtime.handle("merge", [.record(base), .record(["field2": .null, "new": .int(9)])]))
        XCTAssertEqual(runtime.value(of: "output"), .null)
        let small: Value = .record(["name": .string("opened"), "size": .int(2)])
        XCTAssertTrue(runtime.handle("merge", [small, .record(["name": .string("closed"), "new": .bool(true)])]))
        XCTAssertEqual(runtime.value(of: "output"), .record(["name": .string("closed"), "size": .int(2), "new": .bool(true)]))
    }
}
