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

final class TokenFieldTests: PixelTestCase {
    private enum Code {
        static let tab: UInt16 = 0x30
        static let enter: UInt16 = 0x24
        static let escape: UInt16 = 0x35
        static let backspace: UInt16 = 0x33
        static let delete: UInt16 = 0x75
        static let home: UInt16 = 0x73
        static let left: UInt16 = 0x7B
        static let right: UInt16 = 0x7C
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

    private static let people = #"["id": 1, "title": "Alice"], ["id": 2, "title": "Bob Smith"], ["id": 3, "title": "Charlie Brown"]"#

    private func open(_ people: String = TokenFieldTests.people, failed: String = "", handlers: String = "", theme: LoomTheme = .light) throws {
        window = try LoomHostWindow(title: "Loom", size: CGSize(width: 400, height: 200), thread: Self.thread)
        let document = try LoomCompiler.compile("""
        state people = [\(people)]
        state query = ""
        state after = false
        state seen = []
        state removed = []
        \(handlers)
        VStack(spacing: 10, alignment: .leading) {
            TokenField("Find", text: $query, tokens: people, failed: [\(failed)]).id("to").frame(width: 340).onRemove {
                removed = removed + ["\\(id)"]
                people = filter(people, p => p.id != id)
            }
            Toggle(isOn: $after).accessibilityLabel("After").id("after")
            Spacer()
        }
        """, trust: .app)
        view = LoomView(document: document, context: LoomUIContext(theme: theme, localize: { $0 }), frame: CGRect(origin: .zero, size: window.contentSize), trust: .app)
        window.contentView = view
        window.isKeyWindow = true
        view.updateNow()
    }

    private func field() throws -> LoomTokenizedView {
        let element = try XCTUnwrap(view.element(id: "to"))
        return try XCTUnwrap((view.nativeControl(for: element) as? LoomTokenFieldControl)?.field)
    }

    private func layers() throws -> [LoomTokenizedView.TokenLayer] { try field().tokenLayers.filter { !$0.removing } }

    private func people(_ titles: [String]) -> Value {
        .list(titles.enumerated().map { .record(["id": .int($0.offset + 1), "title": .string($0.element)]) })
    }

    private func set(_ name: String, _ value: Value) {
        view.runtime.set(name, value)
        view.updateNow()
    }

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

    private func middle(_ layer: LoomTokenizedView.TokenLayer) -> CGPoint { CGPoint(x: layer.frame.minX + 12, y: layer.frame.midY) }

    private func cross(_ layer: LoomTokenizedView.TokenLayer) -> CGPoint { CGPoint(x: layer.frame.minX + layer.clear.frame.midX, y: layer.frame.minY + layer.clear.frame.midY) }

    private func readers() throws {
        try window.show(activate: false)
        window.isKeyWindow = true
        probe = AccessibilityProbe(window.native)
        try pump()
    }

    private func tree() throws -> [String] {
        try pump()
        return try probe.tree().split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private func ink(_ rect: CGRect, darker: Bool) throws -> CGRect {
        LoomTransaction.flush()
        var pixels: [UInt32] = []
        for _ in 0..<3 { pixels = try VisualCapture.capture(window.native.root, 2000) }
        let scale = window.backingScaleFactor
        let width = Int((window.contentSize.width * scale).rounded())
        var found = CGRect.null
        func level(_ pixel: UInt32) -> Int { Int((pixel >> 8) & 255) }
        let background = level(pixels[Int(rect.minY * scale) * width + Int(rect.minX * scale)])
        for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
            for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
                let difference = level(pixels[y * width + x]) - background
                if darker ? difference < -40 : difference > 40 {
                    found = found.union(CGRect(x: CGFloat(x) / scale, y: CGFloat(y) / scale, width: 1 / scale, height: 1 / scale))
                }
            }
        }
        return found
    }

    func testTokensWrapAndTheFieldGrows() throws {
        try open()
        let field = try field()
        let titles = ["Alice", "Bob Smith", "Charlie Brown"]
        XCTAssertEqual(field.tokens.map(\.title), titles)
        XCTAssertEqual(field.frame.size, CGSize(width: 340, height: LoomTokenizedView.height(titles: titles, width: 340)))
        XCTAssertEqual(view.element(id: "to")?.frame.height, field.frame.height)
        XCTAssertEqual(try layers().map(\.frame.height), [22, 22, 22])
        set("people", people(["Alice"]))
        XCTAssertEqual(field.frame.height, 30)
        XCTAssertEqual(view.element(id: "to")?.frame.height, 30)
        set("people", people((0..<16).map { "Participant \($0)" }))
        XCTAssertEqual(field.frame.height, 108)
        XCTAssertEqual(view.element(id: "to")?.frame.height, 108)
        XCTAssertEqual(field.bounds.minY, 0)
    }

    func testALongTitleIsCut() throws {
        try open(#"["id": 1, "title": "Long name Long name Long name Long name Long name Long name Long name"]"#)
        let width = try XCTUnwrap(layers().first?.frame.width)
        XCTAssertLessThanOrEqual(width, 330)
        XCTAssertGreaterThan(width, 300)
    }

    func testTypingWritesTheText() throws {
        try open("")
        let field = try field()
        XCTAssertEqual(field.placeholder.opacity, 1)
        XCTAssertTrue(view.focusField(id: "to"))
        XCTAssertTrue(window.firstResponder === field.input)
        type("hello")
        XCTAssertEqual(slot("query"), .string("hello"))
        XCTAssertTrue(field.placeholder.isHidden)
        press(Code.enter)
        XCTAssertEqual(slot("query"), .string("hello"))
        set("query", .string("set"))
        XCTAssertEqual(field.query, "set")
        set("query", .string(""))
        XCTAssertFalse(field.placeholder.isHidden)
    }

    func testBackspaceSelectsThenRemoves() throws {
        try open()
        let field = try field()
        view.focusField(id: "to")
        press(Code.backspace)
        XCTAssertEqual(field.selectedIndex, 2)
        XCTAssertEqual(texts("removed"), [])
        press(Code.backspace)
        XCTAssertEqual(texts("removed"), ["3"])
        XCTAssertEqual(field.tokens.map(\.id), [1, 2])
        XCTAssertNil(field.selectedIndex)
        press(Code.left)
        press(Code.left)
        XCTAssertEqual(field.selectedIndex, 0)
        press(Code.right)
        XCTAssertEqual(field.selectedIndex, 1)
        press(Code.right)
        XCTAssertNil(field.selectedIndex)
        press(Code.delete)
        XCTAssertEqual(field.tokens.count, 2)
        press(Code.left)
        press(Code.delete)
        XCTAssertEqual(texts("removed"), ["3", "2"])
    }

    func testKeysEditTheTextFirst() throws {
        try open()
        let field = try field()
        view.focusField(id: "to")
        type("ab")
        press(Code.backspace)
        press(Code.left)
        XCTAssertNil(field.selectedIndex)
        XCTAssertEqual(slot("query"), .string("a"))
        press(Code.left)
        XCTAssertEqual(field.selectedIndex, 2)
        press(Code.right)
        XCTAssertNil(field.selectedIndex)
        type("b")
        XCTAssertEqual(slot("query"), .string("ab"))
        press(Code.home)
        press(Code.left)
        XCTAssertEqual(field.selectedIndex, 2)
        type("c")
        XCTAssertNil(field.selectedIndex)
        XCTAssertEqual(slot("query"), .string("cab"))
        press(Code.home)
        press(Code.right, .shift)
        press(Code.backspace)
        XCTAssertEqual(slot("query"), .string("ab"))
        XCTAssertNil(field.selectedIndex)
    }

    func testClicks() throws {
        try open()
        let field = try field()
        click(field, middle(try layers()[1]))
        XCTAssertEqual(field.selectedIndex, 1)
        XCTAssertTrue(window.firstResponder === field.input)
        click(field, cross(try layers()[0]))
        XCTAssertEqual(texts("removed"), ["1"])
        XCTAssertEqual(field.tokens.map(\.id), [2, 3])
        window.makeFirstResponder(view)
        click(field, CGPoint(x: field.bounds.maxX - 2, y: field.bounds.maxY - 2))
        XCTAssertTrue(window.firstResponder === field.input)
        XCTAssertTrue(view.hasControl(at: view.convert(middle(try layers()[0]), from: field)))
        let input = view.convert(CGPoint(x: field.input.bounds.midX, y: field.input.bounds.midY), from: field.input)
        XCTAssertEqual(view.textCursor(at: input), .iBeam)
    }

    func testTheWheelScrollsTheTokens() throws {
        try open()
        set("people", people((0..<16).map { "Participant \($0)" }))
        let field = try field()
        let spot = field.convert(CGPoint(x: 100, y: field.bounds.midY), to: nil)
        window.sendEvent(LoomInputEvent(type: .scrollWheel, locationInWindow: spot, timestamp: 0, window: window, scrollingDeltaY: -20))
        XCTAssertEqual(field.bounds.minY, 20)
        let first = try XCTUnwrap(layers().last { field.bounds.contains(middle($0)) })
        click(field, middle(first))
        XCTAssertEqual(field.selectedIndex, field.tokens.firstIndex(of: first.token))
    }

    func testTabPassesThrough() throws {
        try open()
        press(Code.tab)
        XCTAssertTrue(window.firstResponder === (try field().input))
        XCTAssertEqual(view.focused?.style.id, "to")
        XCTAssertTrue(view.focusRing.isHidden)
        press(Code.tab)
        XCTAssertEqual(view.focused?.style.id, "after")
        press(Code.tab, .shift)
        XCTAssertTrue(window.firstResponder === (try field().input))
    }

    func testThePageTakesKeysFirst() throws {
        try open(handlers: "on fieldKey(name, id, send, modifiers) { seen = seen + [name + \" \" + id] }")
        view.routesShortcutKeys = true
        view.focusField(id: "to")
        press(Code.down)
        XCTAssertEqual(texts("seen"), ["down to"])
    }

    func testFailedTokensTurnRed() throws {
        try open(failed: "2")
        XCTAssertEqual(try layers().map(\.isFailed), [false, true, false])
        let red = try field().style.redColor.cgColor
        XCTAssertEqual(try layers()[1].backgroundColor, red)
        view.focusField(id: "to")
        press(Code.left)
        press(Code.left)
        XCTAssertNotEqual(try layers()[1].backgroundColor, red)
    }

    func testATokenIsDrawn() throws {
        try open()
        try pump(800)
        let field = try field()
        let layer = try layers()[2]
        let frame = field.convert(layer.frame, to: nil)
        let title = try ink(frame.insetBy(dx: 8, dy: 4), darker: false)
        XCTAssertFalse(title.isNull)
        XCTAssertGreaterThan(title.width, 60)
        XCTAssertEqual(title.midY, frame.midY, accuracy: 3)
        XCTAssertGreaterThan(title.height, 6)
    }

    func testTextSharesThePlaceholdersBaseline() throws {
        try open("")
        view.focusField(id: "to")
        try pump(600)
        let field = try field()
        let area = field.convert(CGRect(x: 13, y: 1, width: 80, height: 28), to: nil)
        field.input.caret.removeFromSuperlayer()
        let placeholder = try ink(area, darker: true)
        XCTAssertFalse(placeholder.isNull)
        type("Find")
        press(Code.home)
        field.input.caret.removeFromSuperlayer()
        try pump(300)
        let typed = try ink(area, darker: true)
        XCTAssertEqual(typed.minX, placeholder.minX, accuracy: 1)
        XCTAssertEqual(typed.maxY, placeholder.maxY, accuracy: 0.5)
    }

    func testAReaderSeesTheTokens() throws {
        try open()
        try readers()
        let field = try field()
        XCTAssertEqual(try tree(), ["button Alice", "button Bob Smith", "button Charlie Brown", "edit Find", "checkBox After"])
        XCTAssertEqual(try probe.act("Bob Smith", .press, 0, ""), 0)
        try pump()
        XCTAssertEqual(field.selectedIndex, 1)
        XCTAssertTrue(window.firstResponder === field.input)
        XCTAssertTrue(try probe.read("Bob Smith").contains("focused"))
        press(Code.backspace)
        try pump(600)
        XCTAssertEqual(try tree(), ["button Alice", "button Charlie Brown", "edit Find", "checkBox After"])
        XCTAssertEqual(try probe.act("Charlie Brown", .select, 0, ""), 0)
        try pump()
        XCTAssertEqual(field.selectedIndex, 1)
    }

    func testAReaderEditsTheText() throws {
        try open("")
        try readers()
        XCTAssertEqual(try tree(), ["edit Find", "checkBox After"])
        XCTAssertEqual(try probe.act("Find", .focus, 0, ""), 0)
        try pump()
        XCTAssertTrue(window.firstResponder === (try field().input))
        XCTAssertTrue(try probe.read("Find").contains("focused"))
        XCTAssertEqual(try probe.act("Find", .setText, 0, "dogs"), 0)
        try pump()
        view.updateNow()
        XCTAssertEqual(slot("query"), .string("dogs"))
        XCTAssertTrue(try probe.read("Find").contains("edit=dogs"))
    }
}
