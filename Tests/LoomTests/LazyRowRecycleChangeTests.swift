import LoomCompiler
import LoomCore
import LoomGeometry
import XCTest

final class LazyRowRecycleChangeTests: XCTestCase {
    private func open(_ row: String, state: String = "") throws -> (runtime: LoomRuntime, list: Element) {
        let source = """
        state items = []
        \(state)
        ScrollView {
            List {
                for it in items key it.id { \(row) }
            }
        }
        """
        let items = (0..<8).map { Value.record(["id": .int($0), "title": .string("t\($0)")]) }
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source), initialState: ["items": .list(items)], trust: .app)
        return (runtime, try XCTUnwrap(runtime.lazyForEaches.first))
    }

    func testRecyclingARowForAnotherItemDoesNotRunOnChange() throws {
        let (runtime, list) = try open("Text(it.title).onChange(of: it.title) { changes += 1 }", state: "state changes = 0")
        _ = runtime.realize(list, row: 0)
        _ = runtime.flush()
        runtime.unrealize(list, row: 0)
        let row = try XCTUnwrap(runtime.realize(list, row: 4))
        _ = runtime.flush()
        XCTAssertEqual(row.children.first?.style.text, "t4")
        XCTAssertEqual(runtime.value(of: "changes"), .int(0))
    }

    func testRecycledRowRunsOnChangeWhenItsItemChanges() throws {
        let (runtime, list) = try open("Text(it.title).onChange(of: it.title) { changes += 1 }", state: "state changes = 0")
        _ = runtime.realize(list, row: 0)
        _ = runtime.flush()
        runtime.unrealize(list, row: 0)
        _ = runtime.realize(list, row: 4)
        _ = runtime.flush()
        var items = try XCTUnwrap(runtime.value(of: "items")?.asList)
        items[4] = .record(["id": .int(4), "title": .string("edited")])
        runtime.set("items", .list(items))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "changes"), .int(1))
    }
}
