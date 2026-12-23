@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class TabGroupTests: XCTestCase {
    private let size = CGSize(width: 440, height: 100)
    private var events: [String] = []

    private static let bar = """
    meta tabGroup = "tabs"
    meta tabGroupState = "group"
    state tabs = ["a", "b", "c", "d"]
    state group = ["selected": 0, "reorder": false, "hidden": false]
    state shown = true
    state locked = false
    state waiting = false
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
        screen.emitted = { name, args in
            self.events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        events = []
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
}
