@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class PagerTests: XCTestCase {
    func testASwipeSettlesOnTheNearestPage() throws {
        let document = try LoomCompiler.compile("""
        state page = 0
        Pager(selection: $page) {
            Rect().onTap { emit("tap", 0) }
            Rect().onTap { emit("tap", 1) }
            Rect().onTap { emit("tap", 2) }
        }.frame(width: 200, height: 200)
            .onChange { emit("page", newValue) }
        """)
        let size = CGSize(width: 200, height: 200), point = CGPoint(x: 100, y: 100)
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        var events: [String] = []
        screen.emitted = { name, args in
            events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        screen.scroll(point, dx: -120, dy: 0, precise: true)
        screen.down(CGPoint(x: 150, y: 100), button: 0, clicks: 1, modifiers: 0)
        screen.up(CGPoint(x: 150, y: 100), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(events, ["tap 1"])
        screen.frame(size, scale: 1, time: 5)
        XCTAssertEqual(events, ["tap 1", "page 1"])
    }

    func testActionAndCancelledSwipeDetachPreviousPage() throws {
        let document = try LoomCompiler.compile("""
        state page = 0
        VStack(spacing: 0) {
            Button("Calls") { page = 1 }.frame(height: 30)
            Pager(selection: $page) {
                VStack { Text("New chat").frame(width: 100, height: 40).offset(x: 130).onTap { emit("chat") } }.fillWidth().fillHeight()
                VStack { Text("No calls yet") }.fillWidth().fillHeight()
            }.grow()
        }
        """)
        let size = CGSize(width: 300, height: 160)
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        var events: [String] = []
        screen.emitted = { name, _ in events.append(name); return true }
        screen.frame(size, scale: 1, time: 0)
        var pager: Element?
        screen.runtime.root.forEachDescendant { if $0.isPager { pager = $0 } }
        let target = try XCTUnwrap(pager)

        screen.down(CGPoint(x: 150, y: 15), button: 0, clicks: 1, modifiers: 0)
        screen.up(CGPoint(x: 150, y: 15), button: 0, clicks: 1, modifiers: 0)
        screen.frame(size, scale: 1, time: 1)
        XCTAssertEqual(target.selectedPage, 1)
        XCTAssertEqual(target.pagerKeep, -1)
        XCTAssertFalse(target.pageAttached(target.layoutChildren[0]))
        screen.down(CGPoint(x: 15, y: 95), button: 0, clicks: 1, modifiers: 0)
        screen.up(CGPoint(x: 15, y: 95), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(events, [])

        screen.scroll(CGPoint(x: 150, y: 95), dx: 20, dy: 0, precise: true)
        XCTAssertEqual(target.pagerKeep, 0)
        screen.frame(size, scale: 1, time: 5)
        XCTAssertEqual(target.selectedPage, 1)
        XCTAssertEqual(target.pagerKeep, -1)
    }
}
