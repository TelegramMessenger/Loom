import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class UniqueNumericValuesTests: XCTestCase {
    func testMergedNumericListsKeepTheFirstExactValue() throws {
        let doc = try LoomCompiler.compile("""
        state items = []
        on merge(left, right) { items = unique(left + right) }
        Text("")
        """)
        let runtime = LoomRuntime(document: doc)
        let large = 9_007_199_254_740_992
        let left: Value = .list([.double(3), .int(0), .string("3"), .bool(true), .int(large + 1), .int(.max)])
        let right: Value = .list([.int(3), .double(-0.0), .double(3.5), .double(Double(large)), .double(Double(Int.max)), .int(.max)])
        XCTAssertTrue(runtime.handle("merge", [left, right]))
        XCTAssertEqual(runtime.value(of: "items"), .list([
            .double(3), .int(0), .string("3"), .bool(true), .int(large + 1), .int(.max),
            .double(3.5), .double(Double(large)), .double(Double(Int.max)),
        ]))
    }

    func testIntegerFirstAndDoubleFirstRetainTheirRepresentations() throws {
        let doc = try LoomCompiler.compile("""
        state items = []
        on run(values) { items = unique(values) }
        Text("")
        """)
        let runtime = LoomRuntime(document: doc)
        for (first, second) in [(Value.int(1), Value.double(1)), (.double(1), .int(1))] {
            XCTAssertTrue(runtime.handle("run", [.list([first, second])]))
            XCTAssertEqual(runtime.value(of: "items"), .list([first]))
        }
        XCTAssertTrue(runtime.handle("run", [.list([])]))
        XCTAssertEqual(runtime.value(of: "items"), .list([]))
    }
}
