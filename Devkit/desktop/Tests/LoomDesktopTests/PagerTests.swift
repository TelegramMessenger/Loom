@testable import LoomDesktop
import LoomCompiler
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
}
