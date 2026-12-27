@testable import LoomCore
import XCTest

private final class DropSurface: GestureSurface {
    private(set) var looks = 0
    private(set) var relayouts = 0

    func element(_ session: LoomDropSession, _ x: CGFloat, _ y: CGFloat) -> Element? {
        looks += 1
        return hit(runtime.root, CGPoint(x: x, y: y), session.accepts)?.0
    }

    @discardableResult
    func hover(_ session: LoomDropSession, _ x: CGFloat, _ y: CGFloat) -> Bool {
        session.hover(in: runtime, over: { element(session, x, y) }, relayout: { relayouts += 1; updateNow() })
    }

    func drop(_ session: LoomDropSession, _ x: CGFloat, _ y: CGFloat) -> Bool {
        session.drop(on: hit(runtime.root, CGPoint(x: x, y: y), session.lands)?.0, in: runtime)
    }

    var log: [String] { list("log").map(\.text) }
}

final class DropSessionTests: XCTestCase {
    private let cards = """
    state log = []
    state locked = false
    ZStack(alignment: .topLeading) {
        Rect().frame(width: 100, height: 100).disabled(locked)
            .onDropHover { log = log + [hovering ? "card in" : "card out"] }.onDrop { log = log + ["card drop"] }
        Rect().frame(width: 100, height: 100).margin(leading: 100)
            .onDropHover { log = log + [hovering ? "sign in" : "sign out"] }
        Rect().frame(width: 100, height: 100).margin(leading: 200).dropKinds("text")
            .onDrop { log = log + ["note drop"] }
    }.frame(width: 400, height: 300)
        .onDropHover { log = log + [hovering ? "page in" : "page out"] }.onDrop { log = log + ["page drop"] }
    """

    private func files(_ paths: String...) -> LoomDropSession {
        LoomDropSession(LoomDropContents(kinds: DropKinds.files, files: paths))
    }

    func testAViewHearsTheDragOnceWhenItEntersAndOnceWhenItLeaves() throws {
        let surface = try DropSurface(cards), session = files("/a")
        XCTAssertFalse(session.isTaken)
        XCTAssertTrue(surface.hover(session, 50, 50))
        XCTAssertEqual(surface.log, ["page in", "card in"])
        XCTAssertEqual(surface.relayouts, 1)
        XCTAssertTrue(surface.hover(session, 60, 60))
        XCTAssertEqual(surface.log.count, 2)
        XCTAssertEqual(surface.relayouts, 1)
        XCTAssertTrue(surface.hover(session, 150, 50))
        XCTAssertEqual(surface.log.suffix(2), ["card out", "sign in"])
        XCTAssertFalse(surface.hover(session, 450, 50))
        XCTAssertEqual(surface.log.suffix(2), ["sign out", "page out"])
    }

    func testAListIsPulledOnlyNearAnEdgeAndOnlyWhereItCanGoOn() throws {
        let surface = try DropSurface("""
        ScrollView(id: "page") { VStack(spacing: 0) { for i in range(40) key i { Rect().frame(width: 400, height: 50).onDrop {} } } }
            .contentInsets(top: 60).frame(width: 400, height: 300)
        """), list = try XCTUnwrap(surface.runtime.root.nearest { $0.kind == .scroll }), frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        func steps(_ offset: CGFloat) -> [CGFloat] {
            list.scrollOffset.y = offset
            return [-1, 30, 60, 90, 100, 200, 260, 280, 299, 301].map { LoomAutoscroll.step(of: list, for: CGPoint(x: 50, y: $0), in: frame).rounded() }
        }
        XCTAssertEqual(steps(500), [0, -24, -24, -6, 0, 0, 0, 12, 23, 0])
        XCTAssertEqual(steps(0), [0, 0, 0, 0, 0, 0, 0, 12, 23, 0])
        XCTAssertEqual(steps(list.maxScrollOffset), [0, -24, -24, -6, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(LoomAutoscroll.step(of: list, for: CGPoint(x: 401, y: 280), in: frame), 0)
    }

    func testTheEndOfADragIsReportedOnce() throws {
        let surface = try DropSurface(cards), session = files("/a")
        surface.hover(session, 50, 50)
        XCTAssertTrue(session.move(over: nil, in: surface.runtime))
        XCTAssertEqual(surface.log, ["page in", "card in", "card out", "page out"])
        XCTAssertFalse(session.isTaken)
        XCTAssertFalse(session.move(over: nil, in: surface.runtime))
        XCTAssertEqual(surface.log.count, 4)
    }

    func testAViewThatTheHoverBringsUnderThePointerHearsTheDragAtOnce() throws {
        let surface = try DropSurface("""
        state log = []
        state open = false
        ZStack(alignment: .topLeading) { VStack(alignment: .leading, spacing: 0) {
            if open { Rect().frame(width: 100, height: 100).onDropHover { log = log + [hovering ? "banner in" : "banner out"] } }
            Rect().frame(width: 100, height: 100).onDropHover {
                log = log + [hovering ? "card in" : "card out"]
                if hovering { open = true }
            }
        } }.frame(width: 400, height: 300)
        """), session = files("/a")
        XCTAssertTrue(surface.hover(session, 50, 50))
        XCTAssertEqual(surface.log, ["card in", "card out", "banner in"])
        XCTAssertEqual(surface.relayouts, 2)
    }

    func testViewsThatKeepSwappingUnderThePointerDoNotHoldTheDragUp() throws {
        let surface = try DropSurface("""
        state log = []
        state open = false
        ZStack(alignment: .topLeading) { VStack(alignment: .leading, spacing: 0) {
            if open { Rect().frame(width: 100, height: 100).onDropHover { if hovering { log = log + ["banner"]; open = false } } }
            Rect().frame(width: 100, height: 100).onDropHover { if hovering { log = log + ["card"]; open = true } }
        } }.frame(width: 400, height: 300)
        """), session = files("/a")
        surface.hover(session, 50, 50)
        XCTAssertEqual(surface.log, ["card", "banner"])
        XCTAssertEqual(surface.looks, 2)
        XCTAssertEqual(surface.relayouts, 2)
        surface.hover(session, 50, 50)
        XCTAssertEqual(surface.log, ["card", "banner", "card", "banner"])
    }

    func testADragWithNothingToOfferIsNotLookedFor() throws {
        let surface = try DropSurface(cards), session = LoomDropSession(LoomDropContents(kinds: 0))
        XCTAssertFalse(surface.hover(session, 50, 50))
        XCTAssertFalse(surface.drop(session, 50, 50))
        XCTAssertEqual(surface.looks, 0)
        XCTAssertEqual(surface.log, [])
    }

    func testADropGoesToTheInnermostViewThatTakesItAndNotToOneThatOnlyHears() throws {
        let surface = try DropSurface(cards), session = files("/a")
        XCTAssertTrue(surface.drop(session, 50, 50))
        XCTAssertTrue(surface.drop(session, 150, 50))
        XCTAssertTrue(surface.drop(session, 250, 50))
        XCTAssertFalse(surface.drop(session, 450, 50))
        XCTAssertEqual(surface.log, ["card drop", "page drop", "page drop"])
        XCTAssertTrue(surface.drop(LoomDropSession(LoomDropContents(kinds: DropKinds.text, text: "a")), 250, 50))
        XCTAssertEqual(surface.log.last, "note drop")
    }

    func testAnElementThatCannotTakeTheDropRunsNothing() throws {
        let surface = try DropSurface(cards), session = files("/a")
        let sign = try XCTUnwrap(surface.element(session, 150, 50)), card = try XCTUnwrap(surface.element(session, 50, 50))
        XCTAssertFalse(session.drop(on: sign, in: surface.runtime))
        XCTAssertFalse(session.drop(on: nil, in: surface.runtime))
        surface.runtime.set("locked", .bool(true))
        surface.updateNow()
        XCTAssertFalse(session.drop(on: card, in: surface.runtime))
        XCTAssertEqual(surface.log, [])
    }

    func testAViewDisabledUnderThePointerLeavesTheDragToItsParent() throws {
        let surface = try DropSurface(cards), session = files("/a")
        surface.hover(session, 50, 50)
        surface.runtime.set("locked", .bool(true))
        surface.updateNow()
        XCTAssertTrue(surface.hover(session, 50, 50))
        XCTAssertEqual(surface.log, ["page in", "card in", "card out"])
        XCTAssertTrue(surface.drop(session, 50, 50))
        XCTAssertEqual(surface.log.last, "page drop")
    }

    func testOnlyAnAppDocumentSeesTheFilesBeforeTheDrop() throws {
        let source = """
        state seen = []
        Rect().frame(width: 400, height: 300).onDropHover { seen = seen + [[kinds, files, text]] }.onDrop { seen = seen + [[kinds, files, text]] }
        """
        let kinds = Value.list([.string("files"), .string("text")])
        let hidden = Value.list([kinds, .list([]), .string("")])
        let shown = Value.list([kinds, .list([.string("/a"), .string("/b")]), .string("note")])
        for (trust, hovered) in [(LoomTrust.untrusted, hidden), (.user, hidden), (.app, shown)] {
            let surface = try DropSurface(source)
            surface.runtime.trust = trust
            let session = LoomDropSession(LoomDropContents(kinds: DropKinds.files | DropKinds.text, files: ["/a", "/b"], text: "note"))
            surface.hover(session, 50, 50)
            XCTAssertTrue(surface.drop(session, 50, 50))
            XCTAssertEqual(surface.list("seen"), [hovered, shown], "\(trust)")
        }
    }

    func testAHostCanFillInTheFilesOfTheNextDrag() throws {
        let surface = try DropSurface("""
        state seen = []
        Rect().frame(width: 400, height: 300).onDrop { seen = files }
        """), session = files()
        session.contents = LoomDropContents(kinds: DropKinds.files, files: ["/a"])
        XCTAssertTrue(surface.hover(session, 50, 50))
        XCTAssertTrue(surface.drop(session, 50, 50))
        XCTAssertEqual(surface.list("seen"), [.string("/a")])
    }
}
