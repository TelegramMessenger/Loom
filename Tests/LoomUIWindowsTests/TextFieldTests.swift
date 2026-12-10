import Foundation
import XCTest
import LoomCompiler
import LoomCore
import LoomGeometry
import LoomGraphics
import LoomPlatform
import WinSDK
@_spi(LoomTools) @testable import LoomUI
@testable import LoomUICore
@testable import LoomUIWindows

final class TextFieldTests: PixelTestCase {
    private enum Code {
        static let left: UInt16 = 0x7B
        static let right: UInt16 = 0x7C
        static let up: UInt16 = 0x7E
        static let down: UInt16 = 0x7D
        static let home: UInt16 = 0x73
        static let end: UInt16 = 0x77
        static let backspace: UInt16 = 0x33
        static let delete: UInt16 = 0x75
        static let insert: UInt16 = 0x72
        static let enter: UInt16 = 0x24
        static let tab: UInt16 = 0x30
    }

    private var windows: [LoomHostWindow] = []
    private var clipboard = ""
    private var savedRead: (() -> String)?
    private var savedWrite: ((String) -> Void)?

    override func setUp() {
        super.setUp()
        savedRead = LoomClipboard.read
        savedWrite = LoomClipboard.write
        LoomClipboard.read = { [unowned self] in clipboard }
        LoomClipboard.write = { [unowned self] in clipboard = $0 }
    }

    override func tearDown() {
        LoomClipboard.read = savedRead!
        LoomClipboard.write = savedWrite!
        for window in windows { window.close() }
        windows = []
        super.tearDown()
    }

    private func page(_ source: String) throws -> (window: LoomHostWindow, view: LoomView) {
        let window = try LoomHostWindow(title: "Loom", size: CGSize(width: 300, height: 200), thread: Self.thread)
        windows.append(window)
        let document = try LoomCompiler.compile(source, trust: .app)
        let view = LoomView(document: document, frame: CGRect(origin: .zero, size: window.contentSize), trust: .app)
        window.contentView = view
        window.isKeyWindow = true
        view.updateNow()
        return (window, view)
    }

    private func field(_ view: LoomView, _ id: String = "field") throws -> LoomFieldView {
        let e = try XCTUnwrap(view.element(id: id))
        return try XCTUnwrap(view.textField(for: e))
    }

    private func press(_ window: LoomHostWindow, _ code: UInt16, _ modifiers: LoomInputEvent.ModifierFlags = []) {
        window.sendEvent(LoomInputEvent(type: .keyDown, locationInWindow: .zero, timestamp: 0, window: window, modifierFlags: modifiers, keyCode: code))
    }

    private func shortcut(_ window: LoomHostWindow, _ letter: String, _ modifiers: LoomInputEvent.ModifierFlags = []) {
        window.sendEvent(LoomInputEvent(type: .keyDown, locationInWindow: .zero, timestamp: 0, window: window, modifierFlags: modifiers.union(.command), keyCode: 0xFFFF, characters: letter, charactersIgnoringModifiers: letter))
    }

    private func type(_ window: LoomHostWindow, _ text: String) {
        for character in text {
            window.sendEvent(LoomInputEvent(type: .keyDown, locationInWindow: .zero, timestamp: 0, window: window, keyCode: 0xFFFF, characters: String(character), charactersIgnoringModifiers: String(character)))
        }
    }

    private func mouse(_ window: LoomHostWindow, _ type: LoomInputEvent.EventType, _ point: CGPoint, clicks: Int = 1, _ modifiers: LoomInputEvent.ModifierFlags = []) {
        window.sendEvent(LoomInputEvent(type: type, locationInWindow: point, timestamp: 0, window: window, clickCount: clicks, modifierFlags: modifiers))
    }

    private func place(_ field: LoomFieldView, _ offset: Int) -> CGPoint {
        let text = LoomTextLine((field.stringValue as NSString).substring(to: offset), style: LoomTextStyle(font: field.font!))
        return field.convert(CGPoint(x: text.width + 1, y: field.bounds.midY), to: nil)
    }

    private func state(_ view: LoomView, _ name: String = "draft") -> String? {
        view.updateNow()
        return view.runtime.value(of: name)?.asString
    }

    private let form = """
    state draft = ""
    state sent = ""
    VStack(spacing: 10) {
        TextField("Message", text: $draft).onTap { sent = draft; draft = "" }.frame(width: 200, height: 40).id("field")
        Button("Send") { sent = draft }.id("send")
        Text(sent)
    }
    """

    func testTypedTextReachesTheState() throws {
        let (window, view) = try page(form)
        XCTAssertTrue(view.focusField(id: "field"))
        type(window, "hello")
        XCTAssertEqual(state(view), "hello")
        XCTAssertEqual(try field(view).stringValue, "hello")
        press(window, Code.backspace)
        XCTAssertEqual(state(view), "hell")
    }

    func testReturnSubmitsAndTheFieldFollowsTheState() throws {
        let (window, view) = try page(form)
        view.focusField(id: "field")
        type(window, "hello")
        press(window, Code.enter)
        XCTAssertEqual(state(view, "sent"), "hello")
        XCTAssertEqual(state(view), "")
        XCTAssertEqual(try field(view).stringValue, "")
        type(window, "again")
        XCTAssertEqual(state(view), "again")
        XCTAssertEqual(try field(view).stringValue, "again")
    }

    func testAChangeFromThePageKeepsTheCaret() throws {
        let (window, view) = try page("""
        state draft = ""
        TextField("", text: $draft).onChange { draft = upper(draft) }.frame(width: 200, height: 40).id("field")
        """)
        view.focusField(id: "field")
        type(window, "abd")
        press(window, Code.left)
        type(window, "c")
        XCTAssertEqual(state(view), "ABCD")
        XCTAssertEqual(try field(view).stringValue, "ABCD")
        XCTAssertEqual(try field(view).editor.head, 3)
    }

    func testAClickPutsTheCaretWhereItLands() throws {
        let (window, view) = try page(form)
        view.focusField(id: "field")
        type(window, "hello world")
        view.updateNow()
        let field = try field(view)
        mouse(window, .leftMouseDown, place(field, 3))
        XCTAssertEqual(field.editor.selection, NSRange(location: 3, length: 0))
        mouse(window, .leftMouseDragged, place(field, 8))
        XCTAssertEqual(field.editor.selectedText, "lo wo")
        mouse(window, .leftMouseUp, place(field, 8))
        mouse(window, .leftMouseDragged, place(field, 1))
        XCTAssertEqual(field.editor.selectedText, "lo wo")
        mouse(window, .leftMouseDown, place(field, 10), .shift)
        XCTAssertEqual(field.editor.selectedText, "lo worl")
        mouse(window, .leftMouseDown, place(field, 8), clicks: 2)
        XCTAssertEqual(field.editor.selectedText, "world")
        mouse(window, .leftMouseDragged, place(field, 1), clicks: 2)
        XCTAssertEqual(field.editor.selectedText, "hello world")
        mouse(window, .leftMouseDown, place(field, 8), clicks: 3)
        XCTAssertEqual(field.editor.selectedText, "hello world")
    }

    func testAClickOnTheFieldsPaddingFocusesIt() throws {
        let (window, view) = try page(form)
        let field = try field(view)
        XCTAssertFalse(field.isEditing)
        let frame = view.convert(view.absoluteFrame(try XCTUnwrap(view.element(id: "field"))), to: nil)
        mouse(window, .leftMouseDown, CGPoint(x: frame.minX + 2, y: frame.minY + 2))
        XCTAssertTrue(field.isEditing)
        XCTAssertTrue(window.firstResponder === field)
        mouse(window, .leftMouseUp, CGPoint(x: frame.minX + 2, y: frame.minY + 2))
        XCTAssertEqual(state(view, "sent"), "")
        mouse(window, .leftMouseDown, CGPoint(x: 290, y: 190))
        XCTAssertFalse(field.isEditing)
    }

    func testTheCaretShowsWhileTheFieldIsEdited() throws {
        let (window, view) = try page(form)
        let field = try field(view)
        XCTAssertTrue(field.caret.isHidden)
        view.focusField(id: "field")
        XCTAssertFalse(field.caret.isHidden)
        type(window, "ab")
        let before = field.caretFrame.minX
        XCTAssertGreaterThan(before, 5)
        press(window, Code.left)
        XCTAssertLessThan(field.caretFrame.minX, before)
        XCTAssertEqual(field.caret.frame.minX, field.caretFrame.minX, accuracy: 0.01)
        press(window, Code.left, .shift)
        XCTAssertTrue(field.caret.isHidden)
        press(window, Code.home)
        XCTAssertFalse(field.caret.isHidden)
        window.isKeyWindow = false
        XCTAssertTrue(field.caret.isHidden)
        window.isKeyWindow = true
        XCTAssertFalse(field.caret.isHidden)
        window.makeFirstResponder(nil)
        XCTAssertTrue(field.caret.isHidden)
    }

    func testTheCaretIsDrawnInTheTextsColor() throws {
        let (window, view) = try page("""
        state draft = ""
        TextField("", text: $draft).font(size: 24).foreground("#FF0000").frame(width: 200, height: 60).id("field")
        """)
        view.focusField(id: "field")
        let field = try field(view)
        LoomTransaction.flush()
        try LoomCompositionThread.run(milliseconds: 60)
        var pixels: [UInt32] = []
        for _ in 0..<3 { pixels = try VisualCapture.capture(window.native.root, 2000) }
        let scale = window.backingScaleFactor
        let width = Int((window.contentSize.width * scale).rounded())
        let spot = field.convert(CGPoint(x: field.caretFrame.midX, y: field.caretFrame.midY), to: nil)
        let pixel = pixels[Int(spot.y * scale) * width + Int(spot.x * scale)] & 0xFFFFFF
        XCTAssertGreaterThan(pixel >> 16, 200)
        XCTAssertLessThan(pixel >> 8 & 0xFF, 60)
    }

    func testKeysMoveAndDelete() throws {
        let (window, view) = try page(form)
        view.focusField(id: "field")
        let field = try field(view)
        type(window, "one two three")
        press(window, Code.left, .command)
        XCTAssertEqual(field.editor.head, 8)
        press(window, Code.home, .shift)
        XCTAssertEqual(field.editor.selectedText, "one two ")
        press(window, Code.delete)
        XCTAssertEqual(state(view), "three")
        press(window, Code.end)
        press(window, Code.backspace, .command)
        XCTAssertEqual(state(view), "")
        shortcut(window, "z")
        XCTAssertEqual(state(view), "three")
        shortcut(window, "z")
        XCTAssertEqual(state(view), "one two three")
        shortcut(window, "y")
        XCTAssertEqual(state(view), "three")
        shortcut(window, "z", .shift)
        XCTAssertEqual(state(view), "")
    }

    func testTheClipboardIsCutCopiedAndPasted() throws {
        let (window, view) = try page(form)
        view.focusField(id: "field")
        type(window, "hello")
        shortcut(window, "c")
        XCTAssertEqual(clipboard, "")
        shortcut(window, "a")
        shortcut(window, "c")
        XCTAssertEqual(clipboard, "hello")
        press(window, Code.end)
        press(window, Code.insert, .shift)
        XCTAssertEqual(state(view), "hellohello")
        shortcut(window, "a")
        shortcut(window, "x")
        XCTAssertEqual(state(view), "")
        XCTAssertEqual(clipboard, "hellohello")
        clipboard = "two\r\nlines\r\n"
        shortcut(window, "v")
        XCTAssertEqual(state(view), "two lines")
    }

    func testAPageCanTakeAPaste() throws {
        let (window, view) = try page("""
        state draft = ""
        state pasted = ""
        TextField("", text: $draft).frame(width: 200, height: 40).id("field")
        on paste(field, text) { pasted = text }
        """)
        view.focusField(id: "field")
        clipboard = "hello"
        shortcut(window, "v")
        XCTAssertEqual(state(view, "pasted"), "hello")
        XCTAssertEqual(state(view), "")
    }

    func testAPasswordIsHiddenAndStaysOffTheClipboard() throws {
        let (window, view) = try page("""
        state draft = ""
        TextField("Password", text: $draft).secure().frame(width: 200, height: 40).id("field")
        """)
        view.focusField(id: "field")
        type(window, "iiii wwww")
        let field = try field(view)
        XCTAssertTrue(field.isSecure)
        let end = field.caretFrame.minX
        press(window, Code.home)
        for _ in 0..<4 { press(window, Code.right) }
        XCTAssertEqual(field.caretFrame.minX * 9 / 4, end, accuracy: 1)
        shortcut(window, "a")
        shortcut(window, "c")
        XCTAssertEqual(clipboard, "")
        press(window, Code.left)
        press(window, Code.right, .command)
        XCTAssertEqual(field.editor.head, 9)
        press(window, Code.backspace, .command)
        XCTAssertEqual(state(view), "")
    }

    func testTabMovesBetweenFieldsAndButtons() throws {
        let (window, view) = try page("""
        state one = ""
        state two = ""
        VStack {
            TextField("", text: $one).frame(width: 200, height: 40).id("one")
            TextField("", text: $two).frame(width: 200, height: 40).id("two")
            Button("Done") { one = "done" }.id("done")
        }
        """)
        mouse(window, .leftMouseDown, try place(field(view, "one"), 0))
        type(window, "a b")
        press(window, Code.tab)
        XCTAssertTrue(window.firstResponder === (try field(view, "two")))
        type(window, "c d")
        XCTAssertEqual(state(view, "two"), "c d")
        press(window, Code.tab, .shift)
        XCTAssertTrue(window.firstResponder === (try field(view, "one")))
        XCTAssertEqual(try field(view, "one").editor.selectedText, "a b")
        press(window, Code.tab)
        press(window, Code.tab)
        XCTAssertEqual(view.focused?.style.id, "done")
        XCTAssertTrue(window.firstResponder === view)
    }

    func testLongTextScrollsToTheCaret() throws {
        let (window, view) = try page(form)
        view.focusField(id: "field")
        type(window, String(repeating: "wide ", count: 30))
        let field = try field(view)
        XCTAssertLessThanOrEqual(field.caretFrame.maxX, field.bounds.width + 0.01)
        XCTAssertGreaterThan(field.caretFrame.maxX, field.bounds.width - 2)
        press(window, Code.home)
        XCTAssertEqual(field.caretFrame.minX, 0, accuracy: 0.01)
        shortcut(window, "a")
        press(window, Code.delete)
        XCTAssertEqual(field.caretFrame.minX, 0, accuracy: 0.01)
    }

    func testAFieldWithManyLines() throws {
        let (window, view) = try page("""
        state draft = ""
        VStack {
            TextField("", text: $draft).lineLimit(3).frame(width: 120).id("field")
            Spacer()
        }
        """)
        view.focusField(id: "field")
        let field = try field(view)
        let one = field.frame.height
        type(window, "one")
        press(window, Code.enter, .shift)
        type(window, "two words that certainly wrap")
        view.updateNow()
        XCTAssertEqual(state(view), "one\ntwo words that certainly wrap")
        XCTAssertGreaterThan(field.frame.height, one * 1.8)
        let line = field.caretFrame.height
        XCTAssertGreaterThanOrEqual(field.caretFrame.minY, 2 * line - 1)
        XCTAssertLessThanOrEqual(field.caretFrame.maxY, field.bounds.height + 3)
        press(window, Code.home, .command)
        XCTAssertEqual(field.editor.head, 0)
        press(window, Code.end)
        XCTAssertEqual(field.editor.head, 3)
        press(window, Code.down)
        XCTAssertGreaterThan(field.editor.head, 4)
        XCTAssertLessThan(field.editor.head, 10)
        press(window, Code.home)
        XCTAssertEqual(field.editor.head, 4)
        press(window, Code.end)
        let soft = field.editor.head
        XCTAssertLessThan(soft, field.editor.length)
        XCTAssertEqual(field.caretFrame.minY, line, accuracy: 1)
        press(window, Code.right, [])
        press(window, Code.right, [])
        XCTAssertEqual(field.caretFrame.minY, 2 * line, accuracy: 1)
        press(window, Code.up)
        press(window, Code.up)
        press(window, Code.up)
        XCTAssertEqual(field.editor.head, 0)
    }

    func testCharactersArriveWithoutAKeyPress() throws {
        let (window, view) = try page(form)
        view.focusField(id: "field")
        for unit in "é😀\u{8}".utf16 { _ = try window.native.send(0x0102, UInt64(unit), 1) }
        XCTAssertEqual(state(view), "é😀")
    }

    func testShortcutsWorkOnALayoutWithoutLatinLetters() {
        XCTAssertEqual(LoomKeyMap.latin(0x43, "с", .command), "c")
        XCTAssertEqual(LoomKeyMap.latin(0x43, "с", []), "с")
        XCTAssertEqual(LoomKeyMap.latin(0x43, "j", .command), "j")
    }

    func testADisabledFieldTakesNoText() throws {
        let (window, view) = try page("""
        state draft = "fixed"
        TextField("", text: $draft).disabled(true).frame(width: 200, height: 40).id("field")
        """)
        XCTAssertFalse(view.focusField(id: "field"))
        mouse(window, .leftMouseDown, try place(field(view), 0))
        type(window, "x")
        XCTAssertEqual(state(view), "fixed")
    }

    func testTheSelectionIsDrawn() throws {
        let (window, view) = try page("""
        state draft = "mmmmmmmm"
        TextField("", text: $draft).font(size: 24).foreground("#FF0000").frame(width: 200, height: 40).id("field")
        """)
        let field = try field(view)
        func blue() throws -> Int {
            view.updateNow()
            let image = try XCTUnwrap(view.snapshotImage(scale: 1, drawsNativeControls: true))
            let bytes = try LoomDrawingReplay.pixels(try XCTUnwrap(image.drawing), Self.thread)
            return stride(from: 0, to: bytes.count, by: 4).filter { Int(bytes[$0]) - Int(bytes[$0 + 2]) > 40 }.count
        }
        let before = try blue()
        view.focusField(id: "field")
        XCTAssertEqual(field.editor.selectedText, "mmmmmmmm")
        XCTAssertGreaterThan(try blue(), before)
        window.makeFirstResponder(nil)
        XCTAssertEqual(try blue(), before)
    }

    func testTheClipboardKeepsText() throws {
        let own = GetProcessWindowStation()
        let station = CreateWindowStationW(nil, 0, 0x37F, nil)
        try XCTSkipIf(station == nil, "no window station of its own")
        XCTAssertTrue(SetProcessWindowStation(station))
        defer {
            SetProcessWindowStation(own)
            CloseWindowStation(station)
        }
        XCTAssertEqual(try ClipboardText.read(), "")
        try ClipboardText.write("héllo 😀\r\nthere")
        XCTAssertEqual(try ClipboardText.read(), "héllo 😀\r\nthere")
        try ClipboardText.write("")
        XCTAssertEqual(try ClipboardText.read(), "")
    }

    private var offered: LoomEditCommands?
    private var offeredAt = CGPoint.zero

    private func answerMenus(of window: LoomHostWindow, with command: LoomEditCommands = []) {
        offered = nil
        window.showEditMenu = { [unowned self] commands, point in
            offered = commands
            offeredAt = point
            return command
        }
    }

    func testARightClickOffersWhatTheFieldCanDo() throws {
        let (window, view) = try page(form)
        let field = try field(view)
        answerMenus(of: window)
        mouse(window, .rightMouseDown, place(field, 0))
        XCTAssertEqual(offered, [])
        XCTAssertTrue(field.isEditing)
        type(window, "one two")
        mouse(window, .rightMouseDown, place(field, 5))
        XCTAssertEqual(offeredAt, place(field, 5))
        XCTAssertEqual(offered, [.undo, .selectAll])
        XCTAssertEqual(field.editor.selection, NSRange(location: 5, length: 0))
        shortcut(window, "a")
        clipboard = "three"
        mouse(window, .rightMouseDown, place(field, 2))
        XCTAssertEqual(offered, [.undo, .cut, .copy, .paste, .delete])
        XCTAssertEqual(field.editor.selection, NSRange(location: 0, length: 7))
        mouse(window, .rightMouseDown, CGPoint(x: place(field, 7).x + 40, y: place(field, 7).y))
        XCTAssertEqual(offered, [.undo, .paste, .selectAll])
        XCTAssertEqual(field.editor.selection, NSRange(location: 7, length: 0))
    }

    func testAPickedCommandRuns() throws {
        let (window, view) = try page(form)
        let field = try field(view)
        XCTAssertTrue(view.focusField(id: "field"))
        type(window, "one")
        func pick(_ command: LoomEditCommands) {
            answerMenus(of: window, with: command)
            mouse(window, .rightMouseDown, place(field, min(1, field.editor.length)))
        }
        pick(.selectAll)
        XCTAssertEqual(field.editor.selectedText, "one")
        pick(.copy)
        XCTAssertEqual(clipboard, "one")
        pick(.delete)
        XCTAssertEqual(state(view), "")
        pick(.undo)
        XCTAssertEqual(state(view), "one")
        clipboard = ""
        pick(.selectAll)
        pick(.cut)
        XCTAssertEqual(clipboard, "one")
        XCTAssertEqual(state(view), "")
        clipboard = "two"
        pick(.paste)
        XCTAssertEqual(state(view), "two")
    }

    func testASecretFieldOffersNoCopy() throws {
        let (window, view) = try page("""
        state word = ""
        TextField("Password", text: $word).secure().frame(width: 200, height: 40).id("field")
        """)
        XCTAssertTrue(view.focusField(id: "field"))
        type(window, "secret")
        shortcut(window, "a")
        answerMenus(of: window)
        mouse(window, .rightMouseDown, place(try field(view), 1))
        XCTAssertEqual(offered, [.undo, .delete])
    }

    func testTheMenuKeyOpensTheMenuAtTheCaret() throws {
        let (window, view) = try page(form)
        let field = try field(view)
        XCTAssertTrue(view.focusField(id: "field"))
        type(window, "one")
        for (code, modifiers) in [(UInt16(0x6E), LoomInputEvent.ModifierFlags()), (0x6D, .shift)] {
            answerMenus(of: window)
            press(window, code, modifiers)
            XCTAssertEqual(offered, [.undo, .selectAll])
            let caret = field.convert(field.caretFrame, to: nil)
            XCTAssertEqual(offeredAt, CGPoint(x: caret.minX, y: caret.maxY))
        }
        answerMenus(of: window)
        press(window, 0x6D)
        XCTAssertNil(offered)
    }

    func testTheMenuClosesAndThePageRunsMeanwhile() throws {
        let cancelMode: UInt32 = 0x001F
        let (window, _) = try page(form)
        try window.show(activate: false)
        let native = window.native
        var ran = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            ran = true
            _ = try? native.send(cancelMode, 0, 0)
        }
        let started = Date()
        let rescue = DispatchWorkItem { _ = try? native.send(cancelMode, 0, 0) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: rescue)
        let picked = window.showEditMenu?([.paste, .selectAll], CGPoint(x: 20, y: 20))
        rescue.cancel()
        XCTAssertEqual(picked, [])
        XCTAssertTrue(ran)
        XCTAssertLessThan(Date().timeIntervalSince(started), 4)
    }

    func testTheMenuKeyOpensAPagesOwnMenu() throws {
        let (window, view) = try page("""
        state opened = "no"
        VStack(spacing: 10) {
            Button("One") { }
            Button("Two") { }.onMenu { opened = "yes" }
        }
        """)
        press(window, Code.tab)
        press(window, 0x6E)
        XCTAssertEqual(state(view, "opened"), "no")
        press(window, Code.tab)
        press(window, 0x6E)
        XCTAssertEqual(state(view, "opened"), "yes")
    }
}
