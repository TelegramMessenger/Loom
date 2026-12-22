import LoomCompiler
import LoomCore
import XCTest

final class TypedDictionarySpreadTests: XCTestCase {
    private func texts(_ source: String) throws -> [String?] {
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        return LoomRuntime(document: document).root.children.map(\.style.text)
    }

    func testSpreadAfterFieldsKeepsTheDictionaryType() throws {
        XCTAssertEqual(try texts("""
        state scores: [string: int] = ["ann": 3]
        func withDefaults(s: [string: int]) -> [string: int] = ["zoe": 0, "ann": 1, ...s]
        VStack {
            Text(str(withDefaults(scores)["zoe"]))
            Text(str(withDefaults(scores)["ann"]))
        }
        """), ["0", "3"])
    }

    func testAnOptionalDictionaryCanBeSpread() throws {
        XCTAssertEqual(try texts("""
        state extra: [string: int]? = nil
        func withDefaults(s: [string: int]?) -> [string: int] = ["zoe": 5, ...s]
        VStack { Text(str(withDefaults(extra)["zoe"])) }
        """), ["5"])
    }

    func testAConditionalSpreadKeepsTheDictionaryType() throws {
        XCTAssertEqual(try texts("""
        state on = true
        func totals(flag: bool) -> [string: int] = ["ann": 1, ...(flag ? ["zoe": 2] : nil)]
        VStack { Text(str(totals(on)["zoe"])); Text(str(totals(!on)["ann"])) }
        """), ["2", "1"])
    }

    func testAFunctionNamedMergeRecordKeepsItsOwnArguments() throws {
        XCTAssertEqual(try texts("""
        state n: int = 4
        func mergeRecord(n: int) -> [string: int] = ["ann": n]
        func totals(n: int) -> [string: int] = mergeRecord(n)
        VStack { Text(str(totals(n)["ann"])) }
        """), ["4"])
    }

    func testFieldsAroundASpreadAreChecked() {
        let values = [
            #"[...s, "zoe": "bad"]"#,
            #"["zoe": "bad", ...s]"#,
            #"["zoe": 1, ...(count(s) == 0 ? ["ann": "bad"] : ["ann": 2])]"#
        ]
        for type in ["[string: int]", "[string: int]?"] {
            for value in values {
                XCTAssertThrowsError(try LoomCompiler.compile("""
                state scores: [string: int] = ["ann": 3]
                func patched(s: \(type)) -> \(type) = \(value)
                Text(str(patched(scores)))
                """), "\(type) \(value)") { XCTAssertTrue("\($0)".contains("expected int, got string"), "\($0)") }
            }
        }
    }
}
