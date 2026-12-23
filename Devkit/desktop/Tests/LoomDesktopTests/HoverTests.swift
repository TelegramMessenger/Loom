@testable import LoomDesktop
import LoomCompiler
import XCTest

final class HoverTests: XCTestCase {
    private let size = CGSize(width: 200, height: 200)
    private var events: [String] = []

    private func open(_ source: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.emitted = { name, args in
            self.events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    func testLeavingTheWindowReportsTheLastPoint() throws {
        let screen = try open("""
        Rect().frame(width: 100, height: 100).margin(leading: 10, top: 20).onHover { emit("hover", hovering, x, y) }
        """)
        screen.move(CGPoint(x: 15, y: 25), held: false)
        screen.move(CGPoint(x: 30, y: 50), held: false)
        screen.exit()
        XCTAssertEqual(events, ["hover true 5 5", "hover true 20 30", "hover false 20 30"])
    }

    func testMovingOffAViewReportsThePointInThatView() throws {
        let screen = try open("""
        VStack(spacing: 0) {
            Rect().frame(width: 200, height: 40)
            HStack(spacing: 0) {
                Rect().frame(width: 100, height: 160).onHover { emit("left", hovering, x, y) }
                Rect().frame(width: 100, height: 160).onHover { emit("right", hovering, x, y) }
            }
        }
        """)
        screen.move(CGPoint(x: 90, y: 50), held: false)
        screen.move(CGPoint(x: 120, y: 60), held: false)
        screen.move(CGPoint(x: 130, y: 10), held: false)
        XCTAssertEqual(events, ["left true 90 10", "left false 120 20", "right true 20 20", "right false 30 -30"])
    }

    func testARemovedViewReportsTheLastPointItSaw() throws {
        let screen = try open("""
        state shown = true
        VStack(spacing: 0) {
            Rect().frame(width: 200, height: 40)
            VStack(spacing: 0) {
                if shown { Rect().frame(width: 200, height: 160).onHover { emit("hover", hovering, x, y) } }
            }
        }
        """)
        screen.move(CGPoint(x: 20, y: 70), held: false)
        screen.change(0) { $0.set("shown", .bool(false)) }
        screen.frame(size, scale: 1, time: 1)
        screen.move(CGPoint(x: 25, y: 80), held: false)
        XCTAssertEqual(events, ["hover true 20 30", "hover false 20 30"])
    }
}
