import LoomCompiler
@testable import LoomCore
import XCTest

final class AccessibilityActionTests: XCTestCase {
    private func makeRuntime(_ source: String) throws -> LoomRuntime {
        try LoomRuntime(document: LoomCompiler.compile(source))
    }

    private func root(_ source: String) throws -> Element {
        try makeRuntime(source).root
    }

    private func element(_ id: String, in runtime: LoomRuntime) throws -> Element {
        if runtime.root.style.id == id { return runtime.root }
        var match: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { match = $0 } }
        return try XCTUnwrap(match)
    }

    func testNamedActionsKeepTheirIndexAndLeaveOutEmptyNames() throws {
        let runtime = try makeRuntime("""
        state on = true
        state pick = 1
        state name = "Ann"
        Rect().id("view").accessibilityAction([on ? "" : "Install", name]) { }
            .disabled(pick == 2).hidden(pick == 3)
        """)
        let view = try element("view", in: runtime), named = LoomNamedAction.offered(by: view)
        XCTAssertEqual(named.map(\.name), ["Ann"])
        let ann = try XCTUnwrap(named.first)
        XCTAssertEqual(ann.index, 1)
        XCTAssertTrue(ann.isOffered(by: view))
        XCTAssertFalse(LoomNamedAction(name: "Ann", index: 0, action: ann.action).isOffered(by: view))
        XCTAssertFalse(LoomNamedAction(name: "Ann", index: 2, action: ann.action).isOffered(by: view))
        XCTAssertFalse(LoomNamedAction(name: "Ann", index: 1, action: ann.action + 1).isOffered(by: view))
        runtime.set("on", .bool(false))
        _ = runtime.flush()
        XCTAssertEqual(LoomNamedAction.offered(by: view).map(\.name), ["Install", "Ann"])
        XCTAssertTrue(ann.isOffered(by: view))
        runtime.set("pick", .int(2))
        _ = runtime.flush()
        XCTAssertEqual(LoomNamedAction.offered(by: view), [])
        XCTAssertFalse(ann.isOffered(by: view))
        runtime.set("pick", .int(3))
        _ = runtime.flush()
        XCTAssertFalse(ann.isOffered(by: view))
        runtime.set("pick", .int(1))
        runtime.set("name", .string("Bob"))
        _ = runtime.flush()
        XCTAssertFalse(ann.isOffered(by: view))
    }

    func testASingleNameIsOneAction() throws {
        let view = try root("Rect().accessibilityAction(\"Reset\") { }")
        let reset = try XCTUnwrap(LoomNamedAction.offered(by: view).first)
        XCTAssertEqual(reset, LoomNamedAction(name: "Reset", index: 0, action: try XCTUnwrap(view.style.onAccessibilityAction)))
        XCTAssertTrue(reset.isOffered(by: view))
        XCTAssertEqual(LoomNamedAction.offered(by: try root("Rect()")), [])
        XCTAssertEqual(LoomNamedAction.offered(by: try root("Rect().accessibilityAction(\"\") { }")), [])
    }

    func testARowOffersItsSwipesToTheViewsInside() throws {
        let runtime = try makeRuntime("""
        state on = true
        state pick = 1
        HStack {
            VStack { Text("Anna").accessibilityAction("Mute") { }.id("title") }
        }.reveal(leading: [["id": "pin", "title": on ? "Pin" : ""]], trailing: [["id": "mute", "title": "Mute"], ["id": "delete", "title": "Delete"]]) { }
            .disabled(pick == 2).id("row")
        """)
        let row = try element("row", in: runtime), title = try element("title", in: runtime)
        let inside = try XCTUnwrap(LoomSwipeAction.offered(to: title)), own = try XCTUnwrap(LoomSwipeAction.offered(to: row))
        XCTAssertTrue(inside.row === row && own.row === row)
        XCTAssertEqual(inside.options.map(\.title), ["Pin", "Delete"])
        XCTAssertEqual(own.options.map(\.title), ["Pin", "Mute", "Delete"])
        XCTAssertEqual(LoomSwipeAction.action(for: "mute", of: row), try XCTUnwrap(row.style.onReveal))
        XCTAssertNil(LoomSwipeAction.action(for: "archive", of: row))
        runtime.set("on", .bool(false))
        _ = runtime.flush()
        XCTAssertEqual(LoomSwipeAction.offered(to: row)?.options.map(\.title), ["Mute", "Delete"])
        runtime.set("pick", .int(2))
        _ = runtime.flush()
        XCTAssertNil(LoomSwipeAction.offered(to: title))
        XCTAssertNil(LoomSwipeAction.action(for: "mute", of: row))
    }

    func testADisabledViewInsideARowStillOffersTheRowSwipes() throws {
        let runtime = try makeRuntime("""
        HStack {
            Text("Anna").id("title").disabled(true)
        }.reveal(trailing: [["id": "delete", "title": "Delete"]]) { }
        """)
        let title = try element("title", in: runtime)
        let swipe = try XCTUnwrap(LoomSwipeAction.offered(to: title))
        XCTAssertEqual(swipe.options.map(\.title), ["Delete"])
    }

    func testOnlySwipesWithButtonsAreOffered() throws {
        XCTAssertNil(LoomSwipeAction.offered(to: try root("Rect()")))
        let dragged = try root("Rect().reveal(trailing: [[\"id\": \"delete\", \"title\": \"Delete\"]], drag: true) { }")
        XCTAssertEqual(LoomSwipeAction.offered(to: dragged)?.options, [])
        XCTAssertNil(LoomSwipeAction.action(for: "delete", of: dragged))
        let disabled = try root("Rect().disabled(true).reveal(trailing: [[\"id\": \"delete\", \"title\": \"Delete\"]]) { }")
        XCTAssertNil(LoomSwipeAction.offered(to: disabled))
        XCTAssertNil(LoomSwipeAction.action(for: "delete", of: disabled))
    }
}
