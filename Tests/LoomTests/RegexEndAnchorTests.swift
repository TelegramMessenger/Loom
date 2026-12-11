import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class RegexEndAnchorTests: XCTestCase {
    func testCaptureCanStartAtEndOfInput() throws {
        let document = try LoomCompiler.compile("""
        state input = "receipt 🧾"
        state found = false
        state extracted = nil
        state all = []
        state captured = []
        state word = []
        state atStart = []
        on run {
            found = regexMatches(input, "$")
            extracted = regexExtract(input, "$")
            all = regexFindAll(input, "$")
            captured = regexFindAll(input, "($)", 32, 1)
            word = regexFindAll(input, "receipt")
            atStart = regexFindAll(input, "^$")
        }
        Text("")
        """)
        let runtime = LoomRuntime(document: document)
        _ = runtime.handle("run")
        XCTAssertEqual(runtime.value(of: "found"), .bool(true))
        XCTAssertEqual(runtime.value(of: "extracted"), .string(""))
        XCTAssertEqual(runtime.value(of: "all"), .list([.string("")]))
        XCTAssertEqual(runtime.value(of: "captured"), .list([.string("")]))
        XCTAssertEqual(runtime.value(of: "word"), .list([.string("receipt")]))
        XCTAssertEqual(runtime.value(of: "atStart"), .list([]))

        runtime.set("input", .string(""))
        _ = runtime.handle("run")
        XCTAssertEqual(runtime.value(of: "all"), .list([.string("")]))
        XCTAssertEqual(runtime.value(of: "atStart"), .list([.string("")]))
    }
}
