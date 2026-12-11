import Foundation
import XCTest
import LoomCompiler
import LoomCore
import LoomGeometry
import LoomGraphics
import LoomPlatform
@testable import LoomUI
@testable import LoomUICore
@testable import LoomUIWindows

final class SearchFieldTests: PixelTestCase {
    private enum Code {
        static let tab: UInt16 = 0x30
        static let enter: UInt16 = 0x24
        static let escape: UInt16 = 0x35
        static let backspace: UInt16 = 0x33
        static let home: UInt16 = 0x73
        static let down: UInt16 = 0x7D
    }

    private var window: LoomHostWindow!
    private var view: LoomView!
    private var probe: AccessibilityProbe!
    private var clipboard = ""
    private var savedRead: (() -> String)?

    override func setUp() {
        super.setUp()
        savedRead = LoomClipboard.read
        LoomClipboard.read = { [unowned self] in clipboard }
    }

    override func tearDown() {
        LoomClipboard.read = savedRead!
        try? probe?.close()
        probe = nil
        window?.close()
        window = nil
        view = nil
        super.tearDown()
    }

    private func open(_ query: String = "", handlers: String = "") throws {
        window = try LoomHostWindow(title: "Loom", size: CGSize(width: 360, height: 200), thread: Self.thread)
        let document = try LoomCompiler.compile("""
        state query = "\(query)"
        state busy = false
        state after = false
        state seen = []
        state focuses = []
        \(handlers)
        VStack(spacing: 10) {
            SearchField("Search", text: $query).loading(busy).id("search").width(300).onFocus { focuses = focuses + ["\\(focused)"] }
            Toggle(isOn: $after).accessibilityLabel("After").id("after")
        }
        """, trust: .app)
        view = LoomView(document: document, context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(origin: .zero, size: window.contentSize), trust: .app)
        window.contentView = view
        window.isKeyWindow = true
        view.updateNow()
    }

    private func search() throws -> LoomSearchView {
        let element = try XCTUnwrap(view.element(id: "search"))
        return try XCTUnwrap((view.nativeControl(for: element) as? LoomSearchFieldControl)?.search)
    }

    private func input() throws -> LoomFieldView { try XCTUnwrap(search().input) }

    private func press(_ code: UInt16, _ modifiers: LoomInputEvent.ModifierFlags = [], _ characters: String = "") {
        window.sendEvent(LoomInputEvent(type: .keyDown, locationInWindow: .zero, timestamp: 0, window: window, modifierFlags: modifiers, keyCode: code, characters: characters, charactersIgnoringModifiers: characters))
        view.updateNow()
    }

    private func type(_ text: String) {
        for character in text { press(0xFFFF, [], String(character)) }
    }

    private func click(_ target: LoomPlatformView, _ point: CGPoint) {
        let spot = target.convert(point, to: nil)
        for kind in [LoomInputEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(LoomInputEvent(type: kind, locationInWindow: spot, timestamp: 0, window: window))
        }
        view.updateNow()
    }

    private func slot(_ name: String) -> Value { view.runtime.value(of: name) ?? .null }

    private func texts(_ name: String) -> [String] { slot(name).asList?.map(\.text) ?? [] }

    private func pump(_ milliseconds: Int32 = 300) throws {
        LoomTransaction.flush()
        try LoomCompositionThread.run(milliseconds: milliseconds)
    }

    private func ink(_ rect: CGRect) throws -> CGRect {
        LoomTransaction.flush()
        var pixels: [UInt32] = []
        for _ in 0..<3 { pixels = try VisualCapture.capture(window.native.root, 2000) }
        let scale = window.backingScaleFactor
        let width = Int((window.contentSize.width * scale).rounded())
        let background = pixels[Int(rect.midY * scale) * width + Int((rect.maxX - 2) * scale)]
        func level(_ pixel: UInt32) -> Int { Int((pixel >> 8) & 255) }
        var found = CGRect.null
        for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
            for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) where abs(level(pixels[y * width + x]) - level(background)) > 30 {
                found = found.union(CGRect(x: CGFloat(x) / scale, y: CGFloat(y) / scale, width: 1 / scale, height: 1 / scale))
            }
        }
        return found
    }

    private func inkOfText() throws -> CGRect {
        let search = try search()
        return try ink(search.convert(CGRect(x: 34, y: 3, width: 120, height: 24), to: nil))
    }

    func testAnIdleFieldCentersItsPlaceholder() throws {
        try open()
        let search = try search()
        XCTAssertEqual(search.frame.size, CGSize(width: 300, height: 30))
        XCTAssertEqual(search.holder.frame.midX, 150, accuracy: 1)
        XCTAssertTrue(search.clear.isHidden)
        XCTAssertTrue(try input().isHidden)
        XCTAssertFalse(search.placeholder.isHidden)
    }

    func testTypingSearches() throws {
        try open()
        XCTAssertTrue(view.focusField(id: "search"))
        let search = try search()
        XCTAssertEqual(search.state, .focus)
        XCTAssertEqual(search.holder.frame.minX, 10)
        XCTAssertFalse(try input().isHidden)
        XCTAssertFalse(search.clear.isHidden)
        type(" ")
        XCTAssertEqual(search.query, "")
        type("two words ")
        XCTAssertEqual(slot("query"), .string("two words"))
        XCTAssertEqual(search.query, "two words ")
        XCTAssertTrue(search.placeholder.isHidden)
        press(Code.backspace)
        press(Code.backspace, .command)
        XCTAssertEqual(slot("query"), .string("two"))
        press(Code.enter)
        XCTAssertEqual(slot("query"), .string("two"))
        clipboard = "a\nb\n"
        press(0x09, .command, "a")
        press(0x09, .command, "v")
        XCTAssertEqual(slot("query"), .string("a b"))
    }

    func testEscapeClearsAndLeaves() throws {
        try open()
        view.focusField(id: "search")
        type("x")
        press(Code.escape)
        XCTAssertEqual(slot("query"), .string(""))
        XCTAssertEqual(try search().state, .none)
        XCTAssertFalse(window.firstResponder === (try input()))
        XCTAssertTrue(try input().isHidden)
        XCTAssertNil(view.focused)
        XCTAssertEqual(texts("focuses"), ["false", "true", "false", "false"])
        type("y")
        XCTAssertEqual(slot("query"), .string(""))
        press(Code.tab)
        XCTAssertTrue(window.firstResponder === (try input()))
    }

    func testTabPassesThrough() throws {
        try open()
        press(Code.tab)
        XCTAssertTrue(window.firstResponder === (try input()))
        XCTAssertEqual(view.focused?.style.id, "search")
        XCTAssertTrue(view.focusRing.isHidden)
        press(Code.tab)
        XCTAssertEqual(view.focused?.style.id, "after")
        XCTAssertTrue(window.firstResponder === view)
        XCTAssertEqual(try search().state, .none)
        XCTAssertFalse(view.focusRing.isHidden)
        press(Code.tab, .shift)
        XCTAssertTrue(window.firstResponder === (try input()))
        type("kept")
        press(Code.tab)
        XCTAssertEqual(slot("query"), .string("kept"))
        XCTAssertEqual(try search().state, .focus)
        XCTAssertFalse(try input().isHidden)
    }

    func testTheClearButton() throws {
        try open()
        let search = try search()
        click(search, CGPoint(x: 20, y: 15))
        XCTAssertTrue(window.firstResponder === (try input()))
        type("abc")
        let clear = CGPoint(x: search.clear.frame.midX, y: search.clear.frame.midY)
        click(search, clear)
        XCTAssertEqual(slot("query"), .string(""))
        XCTAssertEqual(search.state, .focus)
        click(search, clear)
        XCTAssertEqual(search.state, .none)
        XCTAssertFalse(window.firstResponder === (try input()))
    }

    func testAClickPlacesTheCaret() throws {
        try open("hello")
        let search = try search()
        XCTAssertFalse(try input().isHidden)
        XCTAssertEqual(search.holder.frame.minX, 10)
        XCTAssertTrue(search.placeholder.isHidden)
        let field = try input()
        click(field, CGPoint(x: 1, y: field.bounds.midY))
        type("o")
        XCTAssertEqual(slot("query"), .string("ohello"))
        XCTAssertEqual(view.textCursor(at: view.convert(CGPoint(x: field.bounds.midX, y: field.bounds.midY), from: field)), .iBeam)
        XCTAssertTrue(view.hasControl(at: view.convert(CGPoint(x: 4, y: 15), from: search)))
    }

    func testThePageSetsTheText() throws {
        try open()
        view.runtime.set("query", .string("set"))
        view.updateNow()
        XCTAssertEqual(try search().query, "set")
        XCTAssertFalse(try input().isHidden)
        view.runtime.set("query", .string(""))
        view.updateNow()
        XCTAssertEqual(try search().query, "")
        XCTAssertFalse(try search().placeholder.isHidden)
    }

    func testThePageTakesKeysFirst() throws {
        try open(handlers: "on fieldKey(name, id, send, modifiers) { seen = seen + [name + \" \" + id] }")
        view.routesShortcutKeys = true
        view.focusField(id: "search")
        type("x")
        press(Code.down)
        press(Code.escape)
        XCTAssertEqual(texts("seen"), ["down search", "escape search"])
        XCTAssertEqual(slot("query"), .string("x"))
    }

    func testASpinnerShowsWhileLoading() throws {
        try open()
        view.focusField(id: "search")
        type("x")
        view.runtime.set("busy", .bool(true))
        view.updateNow()
        let search = try search()
        XCTAssertFalse(search.spinner.isHidden)
        XCTAssertTrue(search.clear.isHidden)
        XCTAssertNotNil(search.spinner.animation(forKey: "spin"))
        click(search, CGPoint(x: search.spinner.frame.midX, y: search.spinner.frame.midY))
        XCTAssertEqual(slot("query"), .string(""))
    }

    func testTextSitsWhereThePlaceholderWas() throws {
        try open()
        view.focusField(id: "search")
        try pump(600)
        let placeholder = try inkOfText()
        XCTAssertFalse(placeholder.isNull)
        type("Search")
        press(Code.home)
        try input().caret.removeFromSuperlayer()
        try pump(300)
        let typed = try inkOfText()
        XCTAssertEqual(typed.minX, placeholder.minX, accuracy: 1)
        XCTAssertEqual(typed.minY, placeholder.minY, accuracy: 0.5)
        XCTAssertEqual(typed.maxY, placeholder.maxY, accuracy: 0.5)
    }

    func testTheIconIsDrawn() throws {
        try open()
        view.focusField(id: "search")
        try pump(600)
        let search = try search()
        let icon = try ink(search.convert(CGRect(x: 8, y: 2, width: 26, height: 26), to: nil))
        XCTAssertGreaterThan(icon.width, 8)
        XCTAssertGreaterThan(icon.height, 8)
    }

    func testAReaderSeesTheField() throws {
        try open("cats")
        try window.show(activate: false)
        window.isKeyWindow = true
        probe = AccessibilityProbe(window.native)
        try pump()
        XCTAssertEqual(try probe.tree().split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }, ["edit Search", "checkBox After"])
        XCTAssertTrue(try probe.read("Search").contains("edit=cats"))
        XCTAssertEqual(try probe.act("Search", .focus, 0, ""), 0)
        try pump()
        XCTAssertTrue(window.firstResponder === (try input()))
        XCTAssertTrue(try probe.read("Search").contains("focused"))
        XCTAssertEqual(try probe.act("Search", .setText, 0, "dogs"), 0)
        try pump()
        view.updateNow()
        XCTAssertEqual(slot("query"), .string("dogs"))
    }
}
