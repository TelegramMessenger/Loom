@testable import LoomDesktop
import LoomCompiler
import XCTest

final class HostTests: XCTestCase {
    private let size = CGSize(width: 200, height: 100), point = CGPoint(x: 50, y: 50)

    private func open(_ source: String) throws -> Screen {
        try Screen(document: try LoomCompiler.compile(source), title: "", size: size, state: [:])
    }

    private func click(_ screen: Screen) {
        screen.down(point, button: 0, clicks: 1, modifiers: 0)
        screen.up(point, button: 0, clicks: 1, modifiers: 0)
    }

    func testSourcesFeedTheirState() throws {
        let screen = try open("""
        import time
        state now = 0 from time.now(1000)
        Rect().fillWidth().fillHeight().onTap { emit("now", now > 0) }
        """)
        var value = ""
        screen.emitted = { value = $0 + " " + ($1.first?.text ?? ""); return true }
        screen.frame(size, scale: 1, time: 0)
        click(screen)
        XCTAssertEqual(value, "now true")
    }

    func testAnEmbeddedScreenTakesThePress() throws {
        let window = try open("Media(\"screen:child\").fillWidth().fillHeight()"), child = try open("Rect().fillWidth().fillHeight().onTap { emit(\"tap\") }")
        var events: [String] = []
        window.embedded = { $0 == "screen:child" ? child : nil }
        child.emitted = { name, _ in events.append(name); return true }
        window.frame(size, scale: 1, time: 0)
        click(window)
        XCTAssertEqual(events, ["tap"])
    }

    func testASecretFieldGivesItsTextOnlyToTheHost() throws {
        let screen = try open("""
        VStack { TextField("Password").secretField("password").frame(width: 200, height: 100).onChange { emit("changed", newValue.length) } }
        """)
        var submitted = "", events: [String] = []
        screen.submitted = { submitted = $0 + ":" + $1 }
        screen.emitted = { events.append(([$0] + $1.map(\.text)).joined(separator: " ")); return true }
        screen.frame(size, scale: 1, time: 0)
        XCTAssertTrue(screen.focus(on: "password"))
        screen.setText("password", "secret")
        screen.key("enter", modifiers: 0)
        XCTAssertEqual(submitted, "password:secret")
        XCTAssertFalse(events.joined().contains("secret"))
    }

    func testRootFieldKeepsClickFocusAcrossFrames() throws {
        let screen = try open("""
        TextField("Name").id("name").frame(width: 200, height: 100)
        """)
        screen.frame(size, scale: 1, time: 0)
        click(screen)
        XCTAssertTrue(screen.editing)
        screen.frame(size, scale: 1, time: 1)
        screen.type("a")
        screen.frame(size, scale: 1, time: 2)
        screen.type("b")
        XCTAssertEqual(screen.text("name"), "ab")
    }

    func testRootFieldAcceptsTabAndNamedFocusUntilDisabled() throws {
        let screen = try open("""
        state locked = false
        TextField("Name").id("name").disabled(locked)
        """)
        screen.frame(size, scale: 1, time: 0)
        XCTAssertTrue(screen.holds("name"))
        screen.key("tab", modifiers: 0)
        XCTAssertTrue(screen.editing)
        screen.key("escape", modifiers: 0)
        XCTAssertFalse(screen.editing)
        XCTAssertTrue(screen.focus(on: "name"))
        screen.show(["locked": .bool(true)])
        screen.frame(size, scale: 1, time: 1)
        XCTAssertFalse(screen.editing)
        XCTAssertFalse(screen.focus(on: "name"))
        screen.key("tab", modifiers: 0)
        XCTAssertFalse(screen.editing)
    }
}
