import XCTest
import LoomCompiler
import LoomCore
import LoomGeometry
@testable import LoomUI

final class DropPlanTests: XCTestCase {
    func testMakeContentsPrefersFileURLsAndSetsKinds() {
        let modern = LoomDropPlan.makeContents(
            fileURLPaths: ["/tmp/a.png"],
            legacyFilenames: ["/tmp/old.png"],
            hasImageType: true,
            hasStringType: true,
            stringValue: "hello",
            boardName: "drag"
        )
        XCTAssertEqual(modern.files, ["/tmp/a.png"])
        XCTAssertEqual(modern.text, "hello")
        XCTAssertEqual(modern.board, "drag")
        XCTAssertTrue(LoomDropPlan.acceptsKind(modern.kinds, DropKinds.files))
        XCTAssertTrue(LoomDropPlan.acceptsKind(modern.kinds, DropKinds.image))
        XCTAssertTrue(LoomDropPlan.acceptsKind(modern.kinds, DropKinds.text))

        let legacy = LoomDropPlan.makeContents(
            fileURLPaths: [],
            legacyFilenames: ["/tmp/legacy.txt"],
            hasImageType: false,
            hasStringType: false,
            stringValue: "ignored",
            boardName: "drag"
        )
        XCTAssertEqual(legacy.files, ["/tmp/legacy.txt"])
        XCTAssertEqual(legacy.text, "")
        XCTAssertEqual(legacy.kinds, DropKinds.files)
    }

    private func elements(_ source: String) throws -> [String: Element] {
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source))
        var found: [String: Element] = [:]
        func visit(_ e: Element) {
            if !e.style.id.isEmpty { found[e.style.id] = e }
            e.children.forEach(visit)
        }
        visit(runtime.root)
        return found
    }

    func testTheShieldCoversEveryDropTargetInsideTheView() {
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 80)
        var shield = LoomDropShieldPlan()
        XCTAssertNil(shield.area(in: bounds))
        shield.cover(CGRect(x: -10, y: 20, width: 50, height: 40), kinds: DropKinds.files)
        XCTAssertEqual(shield.area(in: bounds), CGRect(x: 0, y: 20, width: 40, height: 40))
        XCTAssertEqual(shield.kinds, DropKinds.files)
        shield.cover(CGRect(x: 60, y: 10, width: 10, height: 10), kinds: DropKinds.text)
        XCTAssertEqual(shield.area(in: bounds), CGRect(x: 0, y: 10, width: 70, height: 50))
        XCTAssertEqual(shield.kinds, DropKinds.files | DropKinds.text)
    }

    func testThereIsNoShieldForTargetsOutsideTheViewOrWithoutASize() {
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 80)
        var outside = LoomDropShieldPlan()
        outside.cover(CGRect(x: 200, y: 0, width: 20, height: 20), kinds: DropKinds.files)
        XCTAssertNil(outside.area(in: bounds))
        var beside = LoomDropShieldPlan()
        beside.cover(CGRect(x: 100, y: 0, width: 20, height: 20), kinds: DropKinds.files)
        XCTAssertNil(beside.area(in: bounds))
        var flat = LoomDropShieldPlan()
        flat.cover(CGRect(x: 10, y: 10, width: 0, height: 20), kinds: DropKinds.files)
        XCTAssertNil(flat.area(in: bounds))
    }

    func testOnlyVisibleEnabledDropTargetsNeedTheShield() throws {
        let e = try elements("""
        state seen = ""
        VStack {
            Rect().frame(width: 10, height: 10).id("drop").onDrop { seen = "drop" }
            Rect().frame(width: 10, height: 10).id("hover").onDropHover { seen = "hover" }
            Rect().frame(width: 10, height: 10).id("off").onDrop { seen = "off" }.disabled(true)
            Rect().frame(width: 10, height: 10).id("hidden").onDrop { seen = "hidden" }.hidden(true)
            Rect().frame(width: 10, height: 10).id("plain")
        }
        """)
        let ids = ["drop", "hover", "off", "hidden", "plain"]
        for id in ids { try XCTUnwrap(e[id]).rendered = true }
        XCTAssertEqual(try ids.filter { LoomDropShieldPlan.covers(try XCTUnwrap(e[$0])) }, ["drop", "hover"])
        try XCTUnwrap(e["drop"]).rendered = false
        XCTAssertFalse(LoomDropShieldPlan.covers(try XCTUnwrap(e["drop"])))
    }
}
