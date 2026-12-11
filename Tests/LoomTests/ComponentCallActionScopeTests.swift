import LoomGeometry
import LoomCompiler
import LoomCore
import XCTest

final class ComponentCallActionScopeTests: XCTestCase {
    private final class Sink: LoomRuntimeDelegate {
        var events: [(String, [Value])] = []
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { events.append((name, args)) }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    private func run(_ source: String, id: String, kind: (Element) -> Int32?, arguments: [Value]) throws -> [(String, [Value])] {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let sink = Sink()
        let rt = LoomRuntime(document: doc)
        rt.delegate = sink
        _ = rt.flush()
        var target: Element?
        rt.root.forEachDescendant { if target == nil, $0.style.id == id { target = $0 } }
        let element = try XCTUnwrap(target)
        rt.perform(action: try XCTUnwrap(kind(element)), on: element, arguments: arguments)
        _ = rt.flush()
        return sink.events
    }

    private let component = """
    state rows = [["key": "a"], ["key": "b"]]
    component Part(key) {
        let idp = key + "-p"
        let s = 3
        ZStack { Rect().frame(width: s, height: s).id(idp) }.id("part-" + key)
    }
    """

    func testOnDragOnComponentCallReadsCallerLocalsAndHandlerValues() throws {
        let source = component + """

        VStack {
            for row in rows key row.key {
                let st = row.key + "!"
                Part(key: row.key).onDrag { emit("drag", row.key, st, dx, dy, ended) }
            }
        }
        """
        let events = try run(source, id: "part-b", kind: { $0.style.onDrag }, arguments: [.double(12), .double(-7), .bool(true), .double(1), .double(2)])
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.1, [.string("b"), .string("b!"), .double(12), .double(-7), .bool(true)])
    }

    func testOnHoverOnComponentCallReadsItsValue() throws {
        let source = component + """

        VStack {
            for row in rows key row.key {
                Part(key: row.key).onHover { emit("hover", row.key, hovering) }
            }
        }
        """
        let events = try run(source, id: "part-a", kind: { $0.style.onHover }, arguments: [.bool(true)])
        XCTAssertEqual(events.first?.1, [.string("a"), .bool(true)])
    }

    func testDuplicateDocumentComponentsAreRejectedButPreludeOverridesStillWork() throws {
        let components = #"""
        component Header { Text("First") }
        export component Header { Text("Second") }
        """#
        let source = components + "\nHeader()"
        XCTAssertThrowsError(try LoomCompiler.compile(source)) { error in
            let failure = error as? CompileError
            XCTAssertEqual(failure?.message, "duplicate component Header")
            XCTAssertEqual(failure?.line, 2)
            XCTAssertEqual(failure?.column, 18)
        }
        let imported = #"import parts from "./parts.loom"; parts.Header()"#
        XCTAssertThrowsError(try LoomCompiler.compile(imported, modules: { path, _ in
            LoomModuleSource(id: path, text: components)
        })) { error in
            XCTAssertTrue(String(describing: error).contains("duplicate component Header"))
        }
        let prelude = try LoomCompiler.PreparedPrelude(components)
        let document = try LoomCompiler.compile("Header()", prelude: prelude)
        XCTAssertEqual(LoomRuntime(document: document).root.style.text, "Second")
        let local = try LoomCompiler.compile(#"component Header { Text("Local") }; Header()"#, prelude: prelude)
        XCTAssertEqual(LoomRuntime(document: local).root.style.text, "Local")
    }
}
