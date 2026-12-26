import LoomCompiler
import LoomCore
import LoomGeometry
import XCTest

final class LazyRowRecycleChangeTests: XCTestCase {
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
