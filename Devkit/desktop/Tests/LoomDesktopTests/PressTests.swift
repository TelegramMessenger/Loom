@testable import LoomDesktop
import LoomCompiler
import XCTest

final class PressTests: XCTestCase {
    func testPressIsReleasedAfterALongPress() throws {
        let document = try LoomCompiler.compile("""
        Rect().frame(width: 100, height: 100)
            .onPress { emit("press", pressed) }
            .onLongPress { emit("hold") }
            .onTap { emit("tap") }
        """)
        let size = CGSize(width: 100, height: 100), point = CGPoint(x: 50, y: 50)
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        var events: [String] = []
        screen.emitted = { name, args in
            events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        screen.down(point, button: 0, clicks: 1, modifiers: 0)
        screen.frame(size, scale: 1, time: 5)
        screen.up(point, button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(events, ["press true", "hold", "press false"])
    }
}
