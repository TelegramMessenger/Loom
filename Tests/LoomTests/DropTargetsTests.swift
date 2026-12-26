import LoomCompiler
@testable import LoomCore
import XCTest

final class DropTargetsTests: XCTestCase {
    private func elements(_ source: String) throws -> [String: Element] {
        let session = LoomLayoutSession(document: try LoomCompiler.compile(source), measurer: FixedMeasurer())
        _ = session.layout(in: CGSize(width: 300, height: 200))
        var found: [String: Element] = [:]
        func visit(_ e: Element) {
            if !e.style.id.isEmpty { found[e.style.id] = e }
            e.children.forEach(visit)
        }
        visit(session.runtime.root)
        return found
    }

    private let nested = """
    state seen = ""
    VStack {
        VStack {
            VStack { Rect().frame(width: 40, height: 40).id("leaf") }.id("plain")
            Rect().frame(width: 40, height: 40).id("text").onDrop { seen = "text" }.dropKinds("text")
            Rect().frame(width: 40, height: 40).id("off").onDrop { seen = "off" }.disabled(true)
        }.id("inner").onDropHover { seen = "inner" }.dropKinds("files,image")
    }.id("outer").onDrop { seen = "outer" }
    """

    func testOnlyEnabledViewsWithAHandlerForTheContentTakeADrop() throws {
        let e = try elements(nested)
        func takers(_ kinds: UInt8) throws -> [String] {
            try ["outer", "inner", "plain", "leaf", "text", "off"].filter { LoomDropTargets.accepts(try XCTUnwrap(e[$0]), kinds: kinds) }
        }
        XCTAssertEqual(try takers(DropKinds.files), ["outer", "inner"])
        XCTAssertEqual(try takers(DropKinds.text), ["outer", "text"])
        XCTAssertEqual(try takers(DropKinds.image | DropKinds.text), ["outer", "inner", "text"])
        XCTAssertEqual(try takers(0), [])
    }

    func testTheChainRunsFromTheOutermostTargetAndSkipsOtherParents() throws {
        let e = try elements(nested)
        XCTAssertEqual(LoomDropTargets.chain(from: e["leaf"], kinds: DropKinds.files).map(\.style.id), ["outer", "inner"])
        XCTAssertEqual(LoomDropTargets.chain(from: e["text"], kinds: DropKinds.text).map(\.style.id), ["outer", "text"])
        XCTAssertTrue(LoomDropTargets.chain(from: nil, kinds: DropKinds.all).isEmpty)
    }

    func testMovingLeavesTheInnermostTargetFirstAndEntersTheOutermostFirst() throws {
        let e = try elements(nested)
        let outer = try XCTUnwrap(e["outer"]), inner = try XCTUnwrap(e["inner"]), text = try XCTUnwrap(e["text"])
        var targets = LoomDropTargets()
        func move(_ chain: [Element]) -> [[String]] {
            let change = targets.move(to: chain)
            return [change.left.map(\.style.id), change.entered.map(\.style.id)]
        }
        XCTAssertTrue(targets.isEmpty)
        XCTAssertEqual(move([outer, inner]), [[], ["outer", "inner"]])
        XCTAssertEqual(move([outer, inner]), [[], []])
        XCTAssertEqual(move([outer, text]), [["inner"], ["text"]])
        XCTAssertEqual(targets.elements.map(\.style.id), ["outer", "text"])
        XCTAssertEqual(move([]), [["text", "outer"], []])
        XCTAssertTrue(targets.isEmpty)
    }

    func testARemovedTargetIsNotReported() throws {
        var targets = LoomDropTargets()
        try autoreleasepool {
            let outer = try XCTUnwrap(try elements(nested)["outer"])
            XCTAssertEqual(targets.move(to: [outer]).entered.count, 1)
        }
        XCTAssertFalse(targets.isEmpty)
        XCTAssertTrue(targets.elements.isEmpty)
        XCTAssertTrue(targets.move(to: []).left.isEmpty)
    }

    func testHoverArgumentsHideTheContentUntilItIsRevealed() {
        let contents = LoomDropContents(kinds: DropKinds.files | DropKinds.text, files: ["/a", "/b"], text: "note", board: "drag")
        let kinds = Value.list([.string("files"), .string("text")]), files = Value.list([.string("/a"), .string("/b")])
        XCTAssertEqual(contents.hoverArguments(revealed: false), [kinds, .list([]), .string("")])
        XCTAssertEqual(contents.hoverArguments(revealed: true), [kinds, files, .string("note")])
        XCTAssertEqual(contents.dropArguments, [kinds, files, .string("note"), .string("drag")])
    }
}
