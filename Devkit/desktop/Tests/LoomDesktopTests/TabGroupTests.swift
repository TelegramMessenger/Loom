@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class TabGroupTests: XCTestCase {
    private let size = CGSize(width: 440, height: 100)
    private static let bar = """
    meta tabGroup = "tabs"
    meta tabGroupState = "group"
    state tabs = ["a", "b", "c", "d"]
    state group = ["selected": 0, "reorder": false, "hidden": false]
    state shown = true
    state locked = false
    state waiting = false
    state log = ""
    on tabPreview(index, animated) { log = log + "p" + str(index) + (animated ? "a" : "") + ";" }
    on tabSelect(index, dragged) {
        log = log + "s" + str(index) + (dragged ? "d" : "") + ";"
        group = ["selected": index, "reorder": group.reorder, "hidden": group.hidden]
    }
    on tabRepeat(index) { log = log + "r" + str(index) + ";" }
    on tabReorder(from, to) { log = log + "m" + str(from) + str(to) + ";" }
    ZStack(alignment: .topLeading) {
        if shown {
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    for i in range(count(tabs)) key tabs[i] {
                        Rect().frame(width: 98, height: 40).margin(leading: 4 + i * 98, top: 4).id("tabs.item." + tabs[i])
                    }
                }.id("tabs.items").frame(width: 400, height: 48)
            }.id("tabs").frame(width: 400, height: 48).margin(leading: 20, top: 10).disabled(locked).busy(waiting)
        }
    }.fillWidth().fillHeight()
    """

    private func open(_ source: String = bar, state: [String: Value] = [:], rightToLeft: Bool = false) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: state, rightToLeft: rightToLeft)
        screen.clock.uptime = { 0 }
        screen.frame(size, scale: 2, time: 0)
        return screen
    }

    private func group(_ selected: Int, reorder: Bool = false, hidden: Bool = false) -> Value {
        .record(LoomRecord(["selected": .int(selected), "reorder": .bool(reorder), "hidden": .bool(hidden)]))
    }

    private func marker(_ screen: Screen, at time: Double) throws -> CGRect {
        screen.frame(size, scale: 2, time: time)
        return try XCTUnwrap(screen.painter.tabs).marker(at: time).frame
    }

    private func still(_ body: () throws -> Void) rethrows {
        let known = LoomStandardLibrary.reduceMotionOverride
        defer { LoomStandardLibrary.reduceMotionOverride = known }
        LoomStandardLibrary.reduceMotionOverride = true
        try body()
    }

    private func item(_ index: Int) -> CGPoint { CGPoint(x: 20 + 4 + 98 * index + 49, y: 34) }
    private func press(_ screen: Screen, _ p: CGPoint) { screen.down(p, button: 0, clicks: 1, modifiers: 0) }
    private func drag(_ screen: Screen, _ p: CGPoint) { screen.move(p, held: true) }
    private func release(_ screen: Screen, _ p: CGPoint) { screen.up(p, button: 0, clicks: 1, modifiers: 0) }
    private func log(_ screen: Screen) -> String { screen.runtime.value(of: "log")?.asString ?? "" }

    private func click(_ screen: Screen, _ p: CGPoint) {
        press(screen, p)
        release(screen, p)
    }

    private func slot(_ index: Int) -> CGRect { CGRect(x: 4 + 98 * index, y: 4, width: 98, height: 40) }

    func testTheMarkerRestsUnderTheSelectedTab() throws {
        for selected in 0..<4 {
            let screen = try open(state: ["group": group(selected)])
            XCTAssertEqual(try marker(screen, at: 1), slot(selected))
            XCTAssertNil(screen.painter.wake)
        }
        XCTAssertEqual(try marker(open(state: ["group": group(9)]), at: 1), slot(3))
        XCTAssertEqual(try marker(open(state: ["group": group(-1)]), at: 1), slot(0))
        XCTAssertEqual(try marker(open(rightToLeft: true), at: 1), slot(3))
    }

    func testTheMarkerSlidesToTheTabThatTheDocumentSelects() throws {
        let screen = try open(), curve = LoomSlideMotion.curve(over: 0.4)
        screen.runtime.set("group", group(2))
        XCTAssertEqual(try marker(screen, at: 1), slot(0))
        XCTAssertNotNil(screen.painter.wake)
        let there = curve.progress(at: 0.1)
        XCTAssertEqual(try marker(screen, at: 1.1).minX, 4 + 196 * there, accuracy: 1e-6)
        screen.runtime.set("group", group(1))
        XCTAssertEqual(try marker(screen, at: 1.1).minX, 4 + 196 * there, accuracy: 1e-6)
        XCTAssertEqual(try marker(screen, at: 1.6), slot(1))
        XCTAssertNil(screen.painter.wake)
    }

    func testReducedMotionMovesTheMarkerAtOnce() throws {
        try still {
            let screen = try open()
            screen.runtime.set("group", group(3))
            XCTAssertEqual(try marker(screen, at: 1), slot(3))
            XCTAssertNil(screen.painter.wake)
        }
    }

    func testANewTabMovesTheMarkerAtOnce() throws {
        let screen = try open(state: ["group": group(3)])
        screen.runtime.set("tabs", .list(["a", "b", "c", "d", "e"].map(Value.string)))
        XCTAssertEqual(try marker(screen, at: 1), LoomTabGroupLayout(size: CGSize(width: 400, height: 48), count: 5, scale: 2).itemFrames[3])
        XCTAssertNil(screen.painter.wake)
    }

    func testTabsBesideTheirSlotAreDrawnInIt() throws {
        let screen = try open(Self.bar.replacingOccurrences(of: "4 + i * 98", with: "i * 90").replacingOccurrences(of: "Rect().frame(width: 98", with: "Image(tabs[i]).frame(width: 80"))
        var drawn: [String: CGRect] = [:]
        screen.painter.art = { name, canvas, rect in
            drawn[name] = canvas.t.bounds(rect)
            return true
        }
        screen.frame(size, scale: 2, time: 1)
        for (index, name) in ["a", "b", "c", "d"].enumerated() { XCTAssertEqual(drawn[name], CGRect(x: 20 + 4 + 98 * CGFloat(index) + 9, y: 14, width: 80, height: 40)) }
    }

    func testAGroupThatLeavesTakesItsMarkerAlong() throws {
        let screen = try open()
        screen.runtime.set("shown", .bool(false))
        screen.frame(size, scale: 2, time: 1)
        XCTAssertEqual(screen.painter.tabs?.isEmpty, true)
        screen.runtime.set("shown", .bool(true))
        screen.runtime.set("group", group(2))
        XCTAssertEqual(try marker(screen, at: 2), slot(2))
        XCTAssertNil(screen.painter.wake)
        XCTAssertNil(try open(Self.bar.replacingOccurrences(of: "meta tabGroup = \"tabs\"\n", with: "")).painter.tabs)
    }

    func testAClickPreviewsThenSelects() throws {
        let screen = try open()
        click(screen, item(2))
        XCTAssertEqual(log(screen), "p2a;s2;p-1a;")
        XCTAssertEqual(try marker(screen, at: 1), slot(2))
        click(screen, item(2))
        XCTAssertEqual(log(screen), "p2a;s2;p-1a;p2a;r2;p-1a;")
        let mirrored = try open(rightToLeft: true)
        click(mirrored, item(0))
        XCTAssertEqual(log(mirrored), "p3a;s3;p-1a;")
    }

    func testAMoveUnderThreePointsStaysAClick() throws {
        let screen = try open()
        press(screen, item(1))
        drag(screen, CGPoint(x: item(1).x + 2, y: 34))
        release(screen, CGPoint(x: item(1).x + 2, y: 34))
        XCTAssertEqual(log(screen), "p1a;s1;p-1a;")
    }

    func testADragPreviewsEachTabAndSelectsTheNearest() throws {
        let screen = try open()
        press(screen, item(0))
        drag(screen, CGPoint(x: item(0).x + 49 + 1, y: 34))
        XCTAssertEqual(try marker(screen, at: 1), CGRect(x: 4 + 50, y: 4, width: 98, height: 40).insetBy(dx: -8, dy: -8))
        XCTAssertNil(screen.painter.wake)
        drag(screen, item(2))
        drag(screen, item(2))
        release(screen, CGPoint(x: item(2).x, y: 99))
        XCTAssertEqual(log(screen), "p0a;p1;p2;s2d;p-1a;")
        XCTAssertEqual(try marker(screen, at: 2), slot(2))
    }

    func testThePressedTabGrowsAndTheMarkerRises() throws {
        let screen = try open(Self.bar.replacingOccurrences(of: "Rect().frame(width: 98", with: "Image(tabs[i]).frame(width: 98"))
        var drawn: [String: CGRect] = [:]
        screen.painter.art = { name, canvas, rect in
            drawn[name] = canvas.t.bounds(rect)
            return true
        }
        let tab = slot(1).offsetBy(dx: 20, dy: 10), grown = tab.insetBy(dx: -98 * 0.075, dy: -3)
        press(screen, item(1))
        screen.frame(size, scale: 2, time: 0.1)
        XCTAssertNotNil(screen.painter.wake)
        let early = try XCTUnwrap(drawn["b"])
        XCTAssertGreaterThan(early.width, tab.width)
        XCTAssertLessThan(early.width, grown.width)
        XCTAssertEqual(try marker(screen, at: 1), slot(1).insetBy(dx: -8, dy: -8))
        XCTAssertEqual(screen.painter.tabs?.marker(at: 1).plate, 1)
        XCTAssertEqual(try XCTUnwrap(drawn["b"]).minX, grown.minX, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(drawn["b"]).height, grown.height, accuracy: 1e-9)
        XCTAssertNil(screen.painter.wake)
        release(screen, item(1))
        XCTAssertEqual(try marker(screen, at: 2), slot(1))
        XCTAssertEqual(screen.painter.tabs?.marker(at: 2).plate, 0)
        XCTAssertEqual(drawn["b"], tab)
        XCTAssertNil(screen.painter.wake)
    }

    func testReducedMotionNeitherGrowsNorRises() throws {
        try still {
            let screen = try open()
            press(screen, item(2))
            XCTAssertEqual(try marker(screen, at: 1), slot(2))
            XCTAssertEqual(screen.painter.tabs?.marker(at: 1).plate, 0)
            release(screen, item(2))
            XCTAssertEqual(log(screen), "p2;s2;p-1a;")
        }
    }

    func testReducedMotionEndsAPressAtOnce() throws {
        let screen = try open()
        press(screen, item(0))
        drag(screen, item(2))
        screen.frame(size, scale: 2, time: 1)
        try still {
            XCTAssertEqual(try marker(screen, at: 1), slot(0))
            XCTAssertEqual(screen.painter.tabs?.marker(at: 1).plate, 0)
            XCTAssertNil(screen.painter.wake)
        }
        release(screen, item(2))
        XCTAssertEqual(log(screen), "p0a;p2;p-1;")
    }

    func testEscapeAndALostWindowKeepTheOldTab() throws {
        let active = Screen.isWindowActive
        defer { Screen.isWindowActive = active }
        var isActive = true
        Screen.isWindowActive = { isActive }
        for leaves in [{ (screen: Screen) in _ = screen.takes("escape", modifiers: 0) }, { _ in isActive = false }] {
            let screen = try open()
            screen.frame(size, scale: 2, time: 0.5)
            press(screen, item(0))
            drag(screen, item(2))
            leaves(screen)
            screen.frame(size, scale: 2, time: 1)
            release(screen, item(2))
            XCTAssertEqual(log(screen), "p0a;p2;p-1a;")
            XCTAssertEqual(try marker(screen, at: 2), slot(0))
        }
    }

    func testDisabledBusyAndHiddenGroupsLetPressesThroughAndEndADrag() throws {
        let states: [(String, Value)] = [("locked", .bool(true)), ("waiting", .bool(true)), ("group", group(0, hidden: true))]
        for (name, value) in states {
            let closed = try open(state: [name: value])
            click(closed, item(2))
            XCTAssertEqual(log(closed), "", name)
            let screen = try open()
            press(screen, item(0))
            drag(screen, item(2))
            screen.runtime.set(name, value)
            screen.frame(size, scale: 2, time: 1)
            release(screen, item(2))
            XCTAssertEqual(log(screen), "p0a;p2;p-1;", name)
        }
    }

    func testAFieldInATabTakesThePressBeforeTheGroup() throws {
        func pressed(_ content: String, in bar: String = Self.bar) throws -> Screen {
            let screen = try open(bar.replacingOccurrences(of: "Rect().frame(", with: "ZStack { \(content) }.frame("))
            screen.type.rects = { _, _, _ in [CGRect(x: 0, y: 0, width: 98, height: 40)] }
            click(screen, item(2))
            return screen
        }
        let field = try pressed("SearchField(\"Find\").fillWidth().fillHeight()")
        XCTAssertEqual(log(field), "")
        XCTAssertEqual(field.painter.field?.element?.kind, .searchField)
        XCTAssertEqual(log(try pressed("Button(\"Go\") { log = log + \"button;\" }.fillWidth().fillHeight()")), "p2a;s2;p-1a;")
        let hidden = "Text { Span(\"MM\").spoiler() }.frame(width: 98, height: 40).onTextAction { log = log + phase + \";\" }"
        XCTAssertEqual(log(try pressed(hidden)), "p2a;s2;p-1a;")
        XCTAssertEqual(log(try pressed(hidden, in: Self.bar.replacingOccurrences(of: "meta tabGroup = \"tabs\"\n", with: ""))), "reveal;")
    }

    func testPressesBesideTheRoundEndsFallThrough() throws {
        let screen = try open()
        click(screen, CGPoint(x: 21, y: 11))
        XCTAssertEqual(log(screen), "")
        click(screen, CGPoint(x: 21, y: 34))
        XCTAssertEqual(log(screen), "p0a;r0;p-1a;")
    }

    func testAScreenReaderSeesTheTabsAndPressesTheirOwnHandlers() throws {
        let read = { (handler: String) in
            Self.bar.replacingOccurrences(of: ".id(\"tabs.item.\" + tabs[i])", with: ".id(\"tabs.item.\" + tabs[i])\(handler).accessibility(tabs[i], role: \"radioButton\", value: i == group.selected)")
                .replacingOccurrences(of: ".id(\"tabs\")", with: ".id(\"tabs\").accessibility(\"Tabs\", role: \"tabGroup\")")
        }
        for (handler, pressed) in [("", false), (".onTap { group = [\"selected\": i, \"reorder\": false, \"hidden\": false] }", true)] {
            let screen = try open(read(handler), state: ["group": group(1)])
            let nodes = screen.accessNodes(), tab = try XCTUnwrap(nodes.last)
            XCTAssertEqual(nodes.map(\.label), ["Tabs", "a", "b", "c", "d"])
            XCTAssertEqual(nodes.map(\.on), [nil, false, true, false, false])
            XCTAssertEqual(tab.allowed.contains(.press), pressed)
            screen.perform(tab, .press, value: .nan, text: "")
            XCTAssertEqual(log(screen), "")
            XCTAssertEqual(try marker(screen, at: 1), slot(1))
            XCTAssertEqual(try marker(screen, at: 1.2).minX > slot(1).minX, pressed)
            XCTAssertEqual(try marker(screen, at: 2), slot(pressed ? 3 : 1))
            XCTAssertEqual(screen.accessNodes().map(\.on), [nil, false, !pressed, false, pressed])
        }
    }
}
