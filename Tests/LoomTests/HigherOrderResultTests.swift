import XCTest
import LoomCompiler
import LoomCore

final class HigherOrderResultTests: XCTestCase {
    func testSpecializedReturnsRejectValuesOutsideTheirAnnotation() {
        for (declaration, call, message) in [
            ("func result(f: fn) -> int = \"wrong\"", "result(x => x)", "expected int, got string"),
            ("func result<T>(v: T, f: fn) -> [T]? { let answer = false; return [answer] }", "result(5, x => x)", "expected int, got bool"),
            ("func result(v: bool, f: fn) -> int = v ? f(1) : \"other\"", "result(true, x => x)", "expected int, got string"),
            ("func result(f: fn) -> int = f(1)", "result(x => \"wrong \" + x)", "expected int, got string"),
            ("func result(f: fn) -> int { let value = 2; return f(value) }", "result(x => false)", "expected int, got bool"),
            ("func result(f: fn) -> int { let alias = f(1); return alias }", "result(x => false)", "expected int, got bool"),
        ] {
            XCTAssertThrowsError(try LoomCompiler.compile(declaration + "\nText(str(" + call + "))"), declaration) { error in
                XCTAssertEqual((error as? CompileError)?.message, message)
            }
        }
    }

    func testCallbackResultsUseCapturedScopeAndContextualTypes() throws {
        let source = """
        enum Choice { yes, no }
        state offset: int = 2
        func apply<T>(v: T, count: fn) -> T = count(v)
        func pick(f: fn) -> Choice = f(true)
        func pickBound(f: fn) -> Choice { let answer: Choice = f(true); return answer }
        func bound(count: fn) -> string { let alias = count(1); return alias }
        func rows(n: int, f: fn) -> [int]? {
            let item: int = n
            return [f(item)]
        }
        VStack {
            Text(apply("ok", x => x + "!"))
            Text(str(rows(offset, x => x + offset)))
            Text(pick(flag => flag ? .yes : .no))
            Text(pickBound(flag => flag ? .yes : .no))
            Text(bound(x => "answer"))
        }
        """
        let data = try LoomCompiler.compile(source).encoded()
        let decoded = try Document(data: data)
        XCTAssertEqual(decoded.encoded(), data)
        let runtime = LoomRuntime(document: decoded)
        XCTAssertEqual(runtime.root.children.map { $0.style.text }, ["ok!", "[4]", "yes", "yes", "answer"])
        runtime.set("offset", .int(3))
        _ = runtime.flush()
        XCTAssertEqual(runtime.root.children.map { $0.style.text }, ["ok!", "[6]", "yes", "yes", "answer"])
    }

    func testExpressionBodyDoesNotReserveAnExtraFrameForItsReturnCheck() throws {
        let locals = (0..<70).map { "let v\($0) = \($0)" }.joined(separator: "\n")
        let source = """
        state result = 0
        func apply(n: int, f: fn) -> int = f(n)
        on run() {
            \(locals)
            result = apply(v69, x => x + 1)
        }
        Text(str(result))
        """
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source))
        XCTAssertTrue(runtime.handle("run"))
        XCTAssertEqual(runtime.value(of: "result"), .int(70))
    }

    func testGenericReturnCanUseAnImportedRecordAndForwardTheCallback() throws {
        let module = """
        type Row { label: string }
        func mapOne<T>(value: T, f: fn) -> T = f(value)
        func mapped(value: Row, f: fn) -> Row = mapOne(value, f)
        """
        let resolver: LoomModuleResolver = { path, _ in LoomModuleSource(id: path, text: module) }
        let source = #"""
        import helpers from "./helpers.loom"
        state name = "Inbox"
        state row: helpers.Row = ["label": "initial"]
        Text(helpers.mapped(row, x => ["label": name + x.label]).label)
        """#
        let compiled = try LoomCompiler.compile(source, modules: resolver)
        let runtime = LoomRuntime(document: try Document(data: compiled.encoded()))
        XCTAssertEqual(runtime.root.style.text, "Inboxinitial")
        runtime.set("name", .string("New"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.root.style.text, "Newinitial")
        let invalid = source.replacingOccurrences(of: "name + x.label", with: "false")
        XCTAssertThrowsError(try LoomCompiler.compile(invalid, modules: resolver)) { error in
            XCTAssertEqual((error as? CompileError)?.message, "expected string, got bool")
        }
    }

    func testResultDiagnosticsPointToTheCodeBeingCheckedAcrossAnImport() {
        let module = "/shared/helpers.loom"
        let resolver: LoomModuleResolver = { _, _ in
            LoomModuleSource(id: module, text: """

            func broken(f: fn) -> int = "bad"
            func read(f: fn) -> int = f(10)
            func block(f: fn) -> int {
                let v = false
                return v
            }
            """)
        }
        for (body, file, line) in [
            ("Text(str(h.broken(x => x)))", Optional(module), 2),
            ("Text(str(h.block(x => x)))", Optional(module), 4),
            ("Text(str(h.read(\n    x => false)))", nil, 3),
        ] {
            XCTAssertThrowsError(try LoomCompiler.compile("import h from \"./helpers.loom\"\n" + body, modules: resolver)) { error in
                let diagnostic = error as? CompileError
                XCTAssertEqual(diagnostic?.file, file)
                XCTAssertEqual(diagnostic?.line, line)
                XCTAssertTrue(diagnostic?.message.hasPrefix("expected int, got") == true)
            }
        }
    }
}
