import AppKit
@testable import LoomCore
@testable import LoomCompiler
@testable import LoomTools
import LoomUI
import XCTest

final class TestFunctionCallTests: XCTestCase {
    private let screen = """
    import time
    state unit = "bot"
    state peers = [["name": "Ann", "online": true], ["name": "Bo", "online": false], ["name": "Cy", "online": true]]
    let suffix = "s"
    func unitFor(n) = n == 1 ? unit : unit + suffix
    func statusText(info) = info.kind == "bot" ? "\\(info.count) \\(unitFor(info.count))" : "\\(info.count) members"
    func onlineNames(limit) {
        let names = map(filter(peers, p => p.online), p => upper(p.name))
        return join(slice(names, 0, limit), ", ")
    }
    func clamp(x, lo, hi) = "document clamp"
    func half(n: int) -> double = n / 2.0
    func pair(a, b) = [a, b, ["sum": a + b]]
    func unused() = 42
    func applyLabel(value, formatLabel: fn) = formatLabel(value)
    func reset() { unit = "bot" }
    async func load() { await time.sleep(10) }
    on rename(name) { unit = name }
    VStack {
        Text(statusText(["kind": "bot", "count": 2])).id("status")
        Text(onlineNames(5)).id("online")
    }
    """

    private func results(_ tests: String, mock: String? = nil) throws -> [String: String?] {
        let url = try temporaryFolder()
        try screen.write(to: url.appendingPathComponent("c.loom"), atomically: true, encoding: .utf8)
        try tests.write(to: url.appendingPathComponent("c.test.loom"), atomically: true, encoding: .utf8)
        if let mock { try mock.write(to: url.appendingPathComponent("c.mock.json"), atomically: true, encoding: .utf8) }
        let report = try LoomDeveloperTools().test(url.appendingPathComponent("c.loom"))
        return Dictionary(uniqueKeysWithValues: report.tests.map { ($0.name, $0.error) })
    }

    func testExpectCallsPureDocumentFunctionsWithLiteralArguments() throws {
        let found = try results("""
        test "record argument" {
            expect(statusText(["kind": "bot", "count": 3]) == "3 bots")
            expect(statusText(["kind": "bot", "count": 1]) == "1 bot")
            expect(statusText(["kind": "group", "count": 7]) == "7 members")
        }
        test "reads state and lets" {
            set(unit: "user")
            expect(unitFor(2) == "users")
            handle("rename", args: ["admin"])
            expect(unitFor(1) == "admin" && unitFor(4) == "admins")
        }
        test "lambdas and locals" {
            expect(onlineNames(5) == "ANN, CY")
            expect(onlineNames(1) == "ANN")
            set(peers: [])
            expect(onlineNames(5) == "")
        }
        test "document beats a newer built-in" {
            expect(clamp(5, 0, 3) == "document clamp")
        }
        test "numbers lists and records" {
            expect(half(3) == 1.5)
            expect(pair(1, 2) == [1, 2, ["sum": 3]])
            expect(pair(1, 2)[2].sum == 3)
            expect(unused() == 42)
        }
        test "explicit call" {
            expect(call("statusText", [["kind": "bot", "count": 3]]) == "3 bots")
            expect(call("unused") == 42)
            expect(call("clamp", [1, 2, 3]) == "document clamp")
        }
        test "arguments from state" {
            set(unit: unitFor(5))
            expect(state("unit") == "bots")
            expect(statusText(["kind": "bot", "count": count(state("peers"))]) == "3 botss")
        }
        """)
        for (name, error) in found { XCTAssertNil(error, name) }
        XCTAssertEqual(found.count, 7)
    }

    func testFailureShowsTheValueTheFunctionReturned() throws {
        let found = try results("""
        test "wrong" {
            expect(statusText(["kind": "bot", "count": 3]) == "3 bot")
        }
        """)
        XCTAssertEqual(found["wrong"] ?? nil, "expectation failed: statusText([\"kind\": \"bot\", \"count\": 3]) == \"3 bot\": statusText([\"kind\": \"bot\", \"count\": 3]) is \"3 bots\", expected \"3 bot\"")
    }

    func testCallsThatAreNotPureFunctionsNameTheWayOut() throws {
        let found = try results("""
        test "arity" { expect(unitFor(1, 2) == "") }
        test "handler" { expect(rename("x") == nil) }
        test "action" { expect(reset() == nil) }
        test "async" { expect(load() == nil) }
        test "higher order" { expect(applyLabel(1, 2) == nil) }
        test "library" { expect(time.now() == nil) }
        test "unknown" { expect(shownCount() == 3) }
        test "call form" { expect(call(1) == nil) }
        test "call list" { expect(call("unitFor", 1) == nil) }
        """)
        XCTAssertEqual(found["arity"] ?? nil, "unitFor takes 1 argument, the test passes 2")
        XCTAssertEqual(found["handler"]??.hasPrefix("rename is an on handler, and a test expression calls only pure functions; run it with handle(\"rename\", args: […])"), true, "\(String(describing: found["handler"]))")
        XCTAssertEqual(found["action"]??.hasPrefix("reset is an action function"), true, "\(String(describing: found["action"]))")
        XCTAssertEqual(found["async"]??.hasPrefix("load is an async func"), true, "\(String(describing: found["async"]))")
        XCTAssertEqual(found["higher order"]??.hasPrefix("applyLabel takes a function argument"), true, "\(String(describing: found["higher order"]))")
        XCTAssertEqual(found["library"]??.hasPrefix("time.now is a library function"), true, "\(String(describing: found["library"]))")
        XCTAssertEqual(found["unknown"]??.hasPrefix("unknown function shownCount in a test: the document has no func shownCount."), true, "\(String(describing: found["unknown"]))")
        XCTAssertEqual(found["call form"]??.hasPrefix("call takes a function name and a list of arguments"), true, "\(String(describing: found["call form"]))")
        XCTAssertEqual(found["call list"]??.hasPrefix("the arguments of call(\"unitFor\", …) must be a list"), true, "\(String(describing: found["call list"]))")
    }

    func testScenarioExpectationsCallDocumentFunctions() throws {
        let found = try results("""
        test "renamed" {
            scenario("renamed")
            expect(unitFor(2) == "users")
        }
        """, mock: """
        {"scenarios": {"renamed": {"actions": [{"set": {"unit": "user"}}, {"expect": "statusText([\\"kind\\": \\"bot\\", \\"count\\": 2]) == \\"2 users\\""}]}}}
        """)
        XCTAssertEqual(found["renamed"], .some(nil))
    }

    func testFixtureBesideAModuleCallsItsFunctions() throws {
        let url = try temporaryFolder()
        try "func double(n) = n * 2\nfunc label(n) = \"x\" + str(double(n))\n".write(to: url.appendingPathComponent("m.loom"), atomically: true, encoding: .utf8)
        try "test \"module\" {\n    expect(label(2) == \"x4\")\n}\ntest \"fails\" {\n    expect(double(1) == 3)\n}\n".write(to: url.appendingPathComponent("m.test.loom"), atomically: true, encoding: .utf8)
        let report = try LoomDeveloperTools().test(url.appendingPathComponent("m.test.loom"))
        let found = Dictionary(uniqueKeysWithValues: report.tests.map { ($0.name, $0.error) })
        XCTAssertEqual(found.count, 2, "\(found)")
        XCTAssertEqual(found["module"], .some(nil))
        XCTAssertNotNil(found["fails"] ?? nil)
    }
}
