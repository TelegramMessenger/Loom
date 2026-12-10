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

final class KeyFieldTests: PixelTestCase {
    private enum Code {
        static let tab: UInt16 = 0x30
        static let a: UInt16 = 0x00
        static let v: UInt16 = 0x09
        static let enter: UInt16 = 0x24
        static let escape: UInt16 = 0x35
        static let space: UInt16 = 0x31
        static let backspace: UInt16 = 0x33
        static let insert: UInt16 = 0x72
        static let home: UInt16 = 0x73
        static let end: UInt16 = 0x77
        static let left: UInt16 = 0x7B
        static let right: UInt16 = 0x7C
        static let down: UInt16 = 0x7D
        static let up: UInt16 = 0x7E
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

    private func open(_ source: String) throws {
        window = try LoomHostWindow(title: "Loom", size: CGSize(width: 360, height: 200), thread: Self.thread)
        let document = try LoomCompiler.compile(source, trust: .app)
        view = LoomView(document: document, context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(origin: .zero, size: window.contentSize), trust: .app)
        window.contentView = view
        window.isKeyWindow = true
        view.updateNow()
    }

    private func openCode(_ code: String = "", count: Int = 4, locked: Bool = false) throws {
        try open("""
        state code = "\(code)"
        state before = false
        state after = false
        state submits = []
        VStack(spacing: 10) {
            Toggle(isOn: $before).accessibilityLabel("Before").id("before")
            CodeField(count: \(count), code: $code).frame(width: \(count * 48 + 12), height: 40).disabled(\(locked)).id("code").accessibility("Code").onTap { submits = submits + [code] }
            Toggle(isOn: $after).accessibilityLabel("After").id("after")
        }
        """)
    }

    private func openTime(_ time: String = #"["hours": 9, "minutes": 5, "seconds": nil]"#) throws {
        try open("""
        state time = \(time)
        state after = false
        VStack(spacing: 10) {
            TimePicker(time: time).frame(width: 120, height: 30).id("time").onChange { time = newValue }
            Toggle(isOn: $after).accessibilityLabel("After").id("after")
        }
        """)
    }

    private func control<T>(_ id: String, _ find: (LoomNativeControl) -> T?) throws -> T {
        let element = try XCTUnwrap(view.element(id: id))
        return try XCTUnwrap(view.nativeControl(for: element).flatMap(find))
    }

    private func code() throws -> LoomCodeFieldView { try control("code") { ($0 as? LoomCodeFieldControl)?.field } }
    private func picker() throws -> LoomTimePickerView { try control("time") { ($0 as? LoomTimePickerControl)?.picker } }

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
    }

    private func slot(_ name: String) -> Value { view.runtime.value(of: name) ?? .null }

    private func time(_ hours: Int, _ minutes: Int, _ seconds: Int? = nil) -> Value {
        .record(["hours": .int(hours), "minutes": .int(minutes), "seconds": seconds.map { .int($0) } ?? .null])
    }

    private func submits() -> [String] { slot("submits").asList?.map(\.text) ?? [] }

    private func pump(_ milliseconds: Int32 = 300) throws {
        LoomTransaction.flush()
        try LoomCompositionThread.run(milliseconds: milliseconds)
    }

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

    private func words(_ name: String) throws -> Set<String> {
        try pump()
        return Set(try probe.read(name).split(separator: " ").map(String.init))
    }

    private func dark(_ rect: CGRect) throws -> Int {
        LoomTransaction.flush()
        var pixels: [UInt32] = []
        for _ in 0..<3 { pixels = try VisualCapture.capture(window.native.root, 2000) }
        let scale = window.backingScaleFactor
        let width = Int((window.contentSize.width * scale).rounded())
        var count = 0
        for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
            for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) where y * width + x < pixels.count {
                let pixel = pixels[y * width + x]
                if (pixel >> 16) & 255 < 100, (pixel >> 8) & 255 < 100, pixel & 255 < 100 { count += 1 }
            }
        }
        return count
    }

    func testTypedDigitsFillTheCellsAndSubmit() throws {
        try openCode()
        XCTAssertTrue(view.focusField(id: "code"))
        let field = try code()
        XCTAssertTrue(window.firstResponder === field)
        type("123")
        XCTAssertEqual(slot("code"), .string("123"))
        XCTAssertEqual(field.focusedCell, 3)
        XCTAssertEqual(submits(), [])
        type("4")
        XCTAssertEqual(submits(), ["1234"])
        press(Code.backspace)
        XCTAssertEqual(slot("code"), .string("123"))
        XCTAssertEqual(field.focusedCell, 2)
        press(Code.home)
        XCTAssertEqual(field.focusedCell, 0)
        press(Code.left)
        XCTAssertEqual(field.focusedCell, 3)
        type("9")
        press(Code.enter)
        XCTAssertEqual(submits(), ["1234", "1239", "1239"])
    }

    func testTheNumberRowTypesOnAnyKeyboard() throws {
        try openCode()
        view.focusField(id: "code")
        press(18, [], "&")
        press(19, [], "é")
        press(0x53, [.numericPad], "7")
        XCTAssertEqual(slot("code"), .string("127"))
        press(0x53, [.numericPad])
        press(Code.a, [], "a")
        press(Code.a, .command, "a")
        press(Code.space, [], " ")
        XCTAssertEqual(slot("code"), .string("127"))
        XCTAssertEqual(submits(), [])
    }

    func testPastingACode() throws {
        for (key, flags, letter) in [(Code.v, .command, "v"), (Code.insert, .shift, "")] as [(UInt16, LoomInputEvent.ModifierFlags, String)] {
            try openCode("1")
            view.focusField(id: "code")
            clipboard = "12"
            press(key, flags, letter)
            XCTAssertEqual(slot("code"), .string("1"))
            clipboard = "Your code: 56 78"
            press(key, flags, letter)
            XCTAssertEqual(slot("code"), .string("5678"))
            XCTAssertEqual(submits(), ["5678"])
            window.close()
        }
    }

    func testALockedCodeTakesNoDigits() throws {
        try openCode("12", locked: true)
        view.focusField(id: "code")
        type("3")
        press(Code.enter)
        press(Code.space, [], " ")
        XCTAssertEqual(slot("code"), .string("12"))
        XCTAssertEqual(submits(), [])
    }

    func testTabGoesThroughAField() throws {
        try openCode("1")
        press(Code.tab)
        XCTAssertEqual(view.focused?.style.id, "before")
        press(Code.tab)
        XCTAssertTrue(window.firstResponder === (try code()))
        XCTAssertEqual(try code().focusedCell, 1)
        XCTAssertTrue(view.focusRing.isHidden)
        press(Code.tab)
        XCTAssertEqual(view.focused?.style.id, "after")
        XCTAssertNil(try code().focusedCell)
        XCTAssertFalse(view.focusRing.isHidden)
        press(Code.tab, .shift)
        XCTAssertTrue(window.firstResponder === (try code()))
        press(Code.tab, .shift)
        XCTAssertEqual(view.focused?.style.id, "before")
    }

    func testEscapeLeavesAField() throws {
        try openCode()
        view.focusField(id: "code")
        press(Code.escape)
        XCTAssertNil(try code().focusedCell)
        XCTAssertNil(view.focused)
        type("1")
        XCTAssertEqual(slot("code"), .string(""))
        try openTime()
        view.focusField(id: "time")
        press(Code.escape)
        XCTAssertNil(try picker().focusedField)
    }

    func testAClickPicksACell() throws {
        try openCode()
        let field = try code()
        click(field, CGPoint(x: field.cellFrame(2).midX, y: field.cellFrame(2).midY))
        XCTAssertTrue(window.firstResponder === field)
        XCTAssertEqual(field.focusedCell, 2)
        click(field, CGPoint(x: field.cellFrame(2).maxX + 4, y: field.cellFrame(2).midY))
        XCTAssertTrue(window.firstResponder === view)
        XCTAssertNil(field.focusedCell)
        let after = view.rect(of: try XCTUnwrap(view.element(id: "after")))
        click(view, CGPoint(x: after.midX, y: after.midY))
        XCTAssertEqual(slot("after"), .bool(true))
    }

    func testDigitsAreDrawn() throws {
        try openCode("8")
        try pump(500)
        let field = try code()
        XCTAssertGreaterThan(try dark(field.convert(field.cellFrame(0), to: nil)), 20)
        XCTAssertEqual(try dark(field.convert(field.cellFrame(1), to: nil)), 0)
        window.close()
        try openTime()
        try pump(500)
        let picker = try picker()
        XCTAssertGreaterThan(try dark(picker.convert(picker.partFrame(0), to: nil)), 10)
        XCTAssertGreaterThan(try dark(picker.convert(picker.partFrame(1), to: nil)), 10)
    }

    func testTypingATime() throws {
        try openTime()
        press(Code.tab)
        let picker = try picker()
        XCTAssertTrue(window.firstResponder === picker)
        XCTAssertEqual(picker.focusedField, 0)
        type("17")
        XCTAssertEqual(slot("time"), time(17, 5))
        XCTAssertEqual(picker.focusedField, 1)
        press(Code.up)
        XCTAssertEqual(slot("time"), time(17, 6))
        type("39")
        XCTAssertEqual(slot("time"), time(17, 39))
        press(Code.home)
        press(Code.down)
        XCTAssertEqual(slot("time"), time(16, 39))
        press(Code.end)
        XCTAssertEqual(picker.focusedField, 1)
        press(Code.right)
        XCTAssertEqual(picker.focusedField, 0)
        press(Code.tab)
        XCTAssertEqual(view.focused?.style.id, "after")
        XCTAssertNil(picker.focusedField)
    }

    func testAClickPicksAPartOfTheTime() throws {
        try openTime(#"["hours": 1, "minutes": 2, "seconds": 3]"#)
        let picker = try picker()
        click(picker, CGPoint(x: picker.partFrame(2).midX, y: picker.partFrame(2).midY))
        XCTAssertEqual(picker.focusedField, 2)
        click(picker, CGPoint(x: 2, y: 15))
        XCTAssertEqual(picker.focusedField, 2)
        type("8")
        XCTAssertEqual(slot("time"), time(1, 2, 8))
    }

    func testTabScrollsToAField() throws {
        try open("""
        state code = ""
        VStack {
            ScrollView {
                VStack(spacing: 0) {
                    Rect().frame(width: 100, height: 170)
                    CodeField(count: 4, code: $code).frame(width: 204, height: 40).id("code")
                    Rect().frame(width: 100, height: 300)
                }
            }.grow().id("scroll")
        }.fillHeight()
        """)
        press(Code.tab)
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        XCTAssertGreaterThan(scroll.scrollOffset.y, 0)
        let field = try code()
        let shown = field.convert(field.bounds, to: nil)
        XCTAssertLessThanOrEqual(shown.maxY, 200)
        XCTAssertEqual(shown.minY, 170 - scroll.scrollOffset.y, accuracy: 0.5)
    }

    func testAReaderSeesTheCells() throws {
        try openCode("7")
        try readers()
        XCTAssertEqual(try tree(), ["checkBox Before", "group Code", "edit Digit 1 of 4", "edit Digit 2 of 4", "edit Digit 3 of 4", "edit Digit 4 of 4", "checkBox After"])
        XCTAssertTrue(try words("Digit 1 of 4").isSuperset(of: ["edit", "focusable", "edit=7"]))
        XCTAssertEqual(try probe.act("Digit 2 of 4", .setText, 0, "5"), 0)
        try pump()
        XCTAssertEqual(slot("code"), .string("75"))
        XCTAssertTrue(try words("Digit 3 of 4").contains("focused"))
        _ = try probe.events()
        press(Code.right)
        try pump()
        XCTAssertTrue(try probe.events().contains("focus Digit 4 of 4"))
        XCTAssertEqual(try probe.act("Digit 1 of 4", .setText, 0, "9876"), 0)
        try pump()
        XCTAssertEqual(slot("code"), .string("9876"))
        XCTAssertEqual(submits(), ["9876"])
    }

    func testAReaderSeesTheTime() throws {
        try openTime()
        try readers()
        XCTAssertEqual(try tree(), ["group Time", "slider Hours", "slider Minutes", "checkBox After"])
        XCTAssertTrue(try words("Hours").isSuperset(of: ["slider", "focusable", "number=900/0-2300"]))
        XCTAssertEqual(try probe.act("Minutes", .setNumber, 42, ""), 0)
        try pump()
        XCTAssertEqual(slot("time"), time(9, 42))
        XCTAssertEqual(try probe.act("Minutes", .focus, 0, ""), 0)
        try pump()
        XCTAssertTrue(try words("Minutes").isSuperset(of: ["focused", "number=4200/0-5900"]))
        XCTAssertEqual(try picker().focusedField, 1)
    }
}
