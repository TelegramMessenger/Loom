@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class KeyTests: XCTestCase {
    private let size = CGSize(width: 200, height: 100)
    private var events: [String] = []

    override func tearDown() { (Desktop.screen, Desktop.back) = (nil, nil) }

    private func show(_ screen: Screen) -> Screen {
        screen.emitted = { name, args in
            self.events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        Desktop.screen = screen
        return screen
    }

    private func open(_ source: String) throws -> Screen {
        show(try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:]))
    }

    private func openWithPass(_ source: String) throws -> Screen {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = #"[{"name":"ui","summary":"","functions":[{"name":"pass","summary":"","kind":"action","access":"user"}]}]"#
        for (name, text) in ["screen.loom": "import ui\n" + source, "prelude.loom": "", "TelegramLibraries.json": library] {
            try Data(text.utf8).write(to: folder.appendingPathComponent(name))
        }
        return show(try Screen(Options([folder.appendingPathComponent("screen.loom").path, "--prelude", folder.appendingPathComponent("prelude.loom").path])))
    }

    private func press(_ name: String, modifiers: UInt32 = 0) throws -> [String] {
        events = []
        key(0, UInt32(try XCTUnwrap(Screen.keys.firstIndex(of: name), name)), modifiers)
        return events
    }

    func testADocumentGetsKeysByTheirDocumentedNames() throws {
        _ = try open("""
        on key(name, modifiers, repeated) { emit("got", name, join(modifiers, "+"), repeated) }
        Rect().frame(width: 200, height: 100)
        """)
        let names = ["left", "right", "up", "down", "escape", "home", "end", "space"].map { ($0, $0) }
            + [("pageup", "pageUp"), ("pagedown", "pageDown"), ("enter", "return"), ("backspace", "delete"), ("delete", "forwardDelete")]
        for (name, documented) in names { XCTAssertEqual(try press(name), ["got \(documented)  false"]) }
        XCTAssertEqual(try press("down", modifiers: 3), ["got down shift+ctrl false"])
        XCTAssertEqual(try press("down", modifiers: 32), ["got down  true"])
        XCTAssertEqual(try press("tab") + press("c", modifiers: 18), [])
    }

    func testAPassedKeyStillScrolls() throws {
        let screen = try openWithPass("""
        on key(name) { if name == "end" { emit("end") } else { ui.pass() } }
        ScrollView { List(spacing: 0) { for row in range(100) key row { Rect().frame(width: 200, height: 50).onTap { emit("row", row) } } } }
        """)
        func first() -> [String] {
            events = []
            screen.frame(size, scale: 1, time: 1)
            screen.down(CGPoint(x: 100, y: 10), button: 0, clicks: 1, modifiers: 0)
            screen.up(CGPoint(x: 100, y: 10), button: 0, clicks: 1, modifiers: 0)
            return events
        }
        XCTAssertEqual(try press("end"), ["end"])
        XCTAssertEqual(first(), ["row 0"])
        XCTAssertEqual(try press("pagedown"), [])
        XCTAssertEqual(first(), ["row 2"])
    }

    func testEscapeReachesTheDocumentBeforeTheHost() throws {
        _ = try openWithPass("""
        state open = true
        on key(name) { if name == "escape" && open { open = false; emit("closed") } else { ui.pass() } }
        Rect().frame(width: 200, height: 100)
        """)
        Desktop.back = { self.events.append("back"); return true }
        XCTAssertEqual(try press("escape"), ["closed"])
        XCTAssertEqual(try press("escape"), ["back"])
    }

    func testAFocusedFieldKeepsItsKeys() throws {
        let screen = try open("""
        on key(name) { emit("got", name) }
        VStack { TextField("Name").id("name") }
        """)
        XCTAssertTrue(screen.focus(on: "name"))
        XCTAssertEqual(try press("left") + press("escape"), [])
        XCTAssertEqual(try press("left"), ["got left"])
    }

    func testShiftAndAltEnterAddALineBeforeTheHostSubmits() throws {
        let screen = try open("""
        VStack { TextField("Draft").id("draft").lineLimit(4).onTap { emit("send") } }
        """)
        var keys: [String] = []
        screen.pressed = { [weak screen] id, name, _ in
            keys.append(name)
            screen?.submit(id)
            return true
        }
        XCTAssertTrue(screen.focus(on: "draft"))
        XCTAssertEqual(try press("enter", modifiers: 1), [])
        XCTAssertEqual(try press("enter", modifiers: 4), [])
        XCTAssertEqual(screen.text("draft"), "\n\n")
        XCTAssertEqual(keys, [])
        XCTAssertEqual(try press("enter"), ["send"])
        XCTAssertEqual(keys, ["enter"])
        XCTAssertEqual(screen.text("draft"), "\n\n")
    }

    func testShiftEnterAddsALineToASecretFieldUnlessItIsAPassword() throws {
        for (secure, text) in [(false, "\n"), (true, "")] {
            let screen = try open("""
            VStack { TextField("Note").secretField("note").secure(\(secure)).lineLimit(4) }
            """)
            var submissions: [String] = []
            screen.submitted = { _, value in submissions.append(value) }
            XCTAssertTrue(screen.focus(on: "note"))
            XCTAssertEqual(try press("enter", modifiers: 1), [])
            XCTAssertEqual(screen.text("note"), text)
            XCTAssertEqual(submissions, secure ? [""] : [])
            XCTAssertEqual(try press("enter"), [])
            XCTAssertEqual(submissions, secure ? ["", ""] : [text])
        }
    }

    func testAnEmbeddedScreenGetsKeysBeforeTheOneAroundIt() throws {
        let child = try openWithPass("""
        on key(name) { if name == "left" { emit("child", name) } else { ui.pass() } }
        Rect().fillWidth().fillHeight()
        """)
        let window = try open("""
        on key(name) { emit("window", name) }
        VStack(spacing: 0) { Rect().frame(width: 200, height: 50); Media("screen:child").frame(width: 200, height: 50) }
        """)
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        window.move(CGPoint(x: 100, y: 75), held: false)
        XCTAssertEqual(try press("left"), ["child left"])
        XCTAssertEqual(try press("right"), ["window right"])
        window.move(CGPoint(x: 100, y: 25), held: false)
        XCTAssertEqual(try press("left"), ["window left"])
    }

    func testAClosedEmbeddedScreenGetsNoMoreKeys() throws {
        let child = try open("""
        on key(name) { emit("child", name) }
        Rect().fillWidth().fillHeight()
        """)
        let window = try open("""
        state open = true
        on key(name) { emit("window", name) }
        VStack(spacing: 0) { if open { Media("screen:child").frame(width: 200, height: 100) } }
        """)
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        window.move(CGPoint(x: 100, y: 50), held: false)
        XCTAssertEqual(try press("enter"), ["child return"])
        window.show(["open": .bool(false)])
        window.frame(size, scale: 1, time: 1)
        XCTAssertEqual(try press("enter"), ["window return"])
    }
}
