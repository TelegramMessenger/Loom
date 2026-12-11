import Foundation
import XCTest
import LoomCompiler
import LoomCore
import LoomGeometry
import LoomGraphics
import LoomPlatform
@_spi(LoomTools) @testable import LoomUI
@testable import LoomUICore
@testable import LoomUIWindows

final class TextInputTests: PixelTestCase {
    private var windows: [LoomHostWindow] = []

    override func tearDown() {
        for window in windows { window.close() }
        windows = []
        super.tearDown()
    }

    private let form = """
    state draft = ""
    state sent = ""
    VStack(spacing: 10) {
        TextField("Message", text: $draft).onTap { sent = draft; draft = "" }.frame(width: 200, height: 40).id("field")
        TextField("Other", text: $sent).frame(width: 200, height: 40).id("other")
    }
    """

    private func page(_ source: String? = nil) throws -> (window: LoomHostWindow, view: LoomView, field: LoomFieldView, input: TextInput) {
        let window = try LoomHostWindow(title: "Loom", size: CGSize(width: 300, height: 200), thread: Self.thread)
        windows.append(window)
        let document = try LoomCompiler.compile(source ?? form, trust: .app)
        let view = LoomView(document: document, frame: CGRect(origin: .zero, size: window.contentSize), trust: .app)
        window.contentView = view
        window.isKeyWindow = true
        view.updateNow()
        XCTAssertTrue(view.focusField(id: "field"))
        let field = try XCTUnwrap(view.textField(for: XCTUnwrap(view.element(id: "field"))))
        return (window, view, field, try XCTUnwrap(window.input.native))
    }

    private func state(_ view: LoomView, _ name: String = "draft") -> String? {
        view.updateNow()
        return view.runtime.value(of: name)?.asString
    }

    private func press(_ window: LoomHostWindow, _ code: UInt16, _ letter: String = "", _ modifiers: LoomInputEvent.ModifierFlags = []) {
        window.sendEvent(LoomInputEvent(type: .keyDown, locationInWindow: .zero, timestamp: 0, window: window, modifierFlags: modifiers, keyCode: code, characters: letter, charactersIgnoringModifiers: letter))
    }

    func testComposedTextShowsInTheField() throws {
        let (_, view, field, input) = try page()
        try TextServiceProbe.compose(input, "に")
        XCTAssertEqual(field.stringValue, "に")
        XCTAssertEqual(field.composition, NSRange(location: 0, length: 1))
        XCTAssertEqual(state(view), "に")
        try TextServiceProbe.compose(input, "にほん")
        XCTAssertEqual(field.stringValue, "にほん")
        XCTAssertEqual(field.composition, NSRange(location: 0, length: 3))
        XCTAssertEqual(field.editor.head, 3)
        try TextServiceProbe.compose(input, "日本")
        try TextServiceProbe.commit(input)
        XCTAssertNil(field.composition)
        XCTAssertEqual(field.stringValue, "日本")
        XCTAssertEqual(state(view), "日本")
    }

    func testACompositionIsUndoneAtOnce() throws {
        let (window, view, field, input) = try page()
        press(window, 0xFFFF, "a")
        for text in ["に", "にほ", "日本"] { try TextServiceProbe.compose(input, text) }
        try TextServiceProbe.commit(input)
        XCTAssertEqual(field.stringValue, "a日本")
        press(window, 0xFFFF, "z", .command)
        XCTAssertEqual(state(view), "a")
        press(window, 0xFFFF, "y", .command)
        XCTAssertEqual(state(view), "a日本")
    }

    func testACancelledCompositionLeavesNothingToUndo() throws {
        let (window, view, field, input) = try page()
        press(window, 0xFFFF, "a")
        try TextServiceProbe.compose(input, "に")
        try TextServiceProbe.compose(input, "")
        try TextServiceProbe.commit(input)
        XCTAssertEqual(field.stringValue, "a")
        press(window, 0xFFFF, "z", .command)
        XCTAssertEqual(state(view), "")
    }

    func testTheServiceSeesWhatIsTyped() throws {
        let (window, view, field, input) = try page()
        for letter in ["h", "e", "l", "l", "o"] { press(window, 0xFFFF, letter) }
        XCTAssertEqual(try TextServiceProbe.read(input), "hello")
        press(window, 0x33)
        XCTAssertEqual(try TextServiceProbe.read(input), "hell")
        try TextServiceProbe.replace(input, 0, 4, "h\u{1F600}y")
        XCTAssertEqual(field.stringValue, "h\u{1F600}y")
        XCTAssertEqual(field.editor.head, 4)
        XCTAssertEqual(state(view), "h\u{1F600}y")
        press(window, 0x73)
        try TextServiceProbe.compose(input, "x")
        try TextServiceProbe.commit(input)
        XCTAssertEqual(field.stringValue, "xh\u{1F600}y")
    }

    func testAServiceCannotBreakTheLineOfAField() throws {
        let (_, _, field, input) = try page()
        try TextServiceProbe.replace(input, 0, 0, "one\ntwo\n")
        XCTAssertEqual(field.stringValue, "one two")
        XCTAssertEqual(try TextServiceProbe.read(input), "one two")
    }

    func testThePageTakesTheTextWhileComposing() throws {
        let (window, view, field, input) = try page()
        try TextServiceProbe.compose(input, "にほん")
        press(window, 0x24)
        XCTAssertEqual(state(view, "sent"), "にほん")
        XCTAssertEqual(state(view), "")
        XCTAssertEqual(field.stringValue, "")
        XCTAssertNil(field.composition)
        XCTAssertEqual(try TextServiceProbe.read(input), "")
    }

    func testLeavingTheFieldKeepsWhatIsComposed() throws {
        let (window, view, field, input) = try page()
        try TextServiceProbe.compose(input, "に")
        XCTAssertTrue(view.focusField(id: "other"))
        XCTAssertNil(field.composition)
        XCTAssertEqual(state(view), "に")
        XCTAssertTrue(window.input.native === input)
        XCTAssertEqual(try TextServiceProbe.read(input), "")
        window.makeFirstResponder(nil)
        XCTAssertNil(window.input.client)
    }

    func testKeysGoToTheServiceWhileAFieldHasThem() throws {
        let (window, view, _, input) = try page()
        XCTAssertTrue(try TextServiceProbe.takesKeys(input))
        window.makeFirstResponder(nil)
        XCTAssertFalse(try TextServiceProbe.takesKeys(input))
        XCTAssertTrue(view.focusField(id: "other"))
        XCTAssertTrue(try TextServiceProbe.takesKeys(input))
    }

    func testAPasswordIsKeptFromTheService() throws {
        let window = try LoomHostWindow(title: "Loom", size: CGSize(width: 300, height: 200), thread: Self.thread)
        windows.append(window)
        let field = LoomFieldView(frame: CGRect(x: 0, y: 0, width: 200, height: 40))
        let content = LoomPlatformView(frame: CGRect(origin: .zero, size: window.contentSize))
        content.addSubview(field)
        window.contentView = content
        field.isSecure = true
        XCTAssertTrue(window.makeFirstResponder(field))
        XCTAssertNil(window.input.client)
        field.isSecure = false
        XCTAssertTrue(window.input.client === field)
        field.isSecure = true
        XCTAssertNil(window.input.client)
    }

    func testTheServiceKnowsWhereTheTextIs() throws {
        let (window, _, field, input) = try page()
        try TextServiceProbe.compose(input, "mmmm")
        let found = try TextServiceProbe.bounds(input, 4, 0)
        let all = try TextServiceProbe.bounds(input, 0, 4)
        let scale = Float(window.backingScaleFactor)
        let origin = window.native.origin
        let caret = field.convert(field.caretFrame.origin, to: nil)
        XCTAssertEqual(found.x, (origin.x + Float(caret.x)) * scale, accuracy: 2)
        XCTAssertEqual(found.y, (origin.y + Float(caret.y)) * scale, accuracy: 2)
        XCTAssertEqual(all.x + all.width, found.x, accuracy: 2)
        XCTAssertGreaterThan(all.width, 20)
        XCTAssertEqual(all.height, Float(field.caretFrame.height) * scale, accuracy: 2)
    }

    func testAnUnderlineMarksWhatIsComposed() throws {
        let (_, view, field, input) = try page("""
        state draft = ""
        TextField("", text: $draft).font(size: 24).foreground("#FF0000").frame(width: 200, height: 60).id("field")
        """)
        func reds(_ rect: CGRect) throws -> Int {
            view.updateNow()
            let image = try XCTUnwrap(field.snapshot())
            return image.filter { rect.contains($0) }.count
        }
        try TextServiceProbe.compose(input, "nnnn")
        let caret = field.caretFrame
        let strip = CGRect(x: 0, y: caret.maxY - 1, width: caret.minX, height: 1)
        XCTAssertGreaterThan(try reds(strip), Int(caret.minX) - 4)
        try TextServiceProbe.commit(input)
        XCTAssertEqual(try reds(strip), 0)
    }
}

private extension LoomFieldView {
    func snapshot() throws -> [CGPoint]? {
        guard let view = hostPage, let image = view.snapshotImage(scale: 1, drawsNativeControls: true), let drawing = image.drawing else { return nil }
        let bytes = try LoomDrawingReplay.pixels(drawing, PixelTestCase.thread)
        let origin = convert(CGPoint.zero, to: view)
        return stride(from: 0, to: bytes.count, by: 4).compactMap { at in
            guard bytes[at + 2] > 200, bytes[at] < 60, bytes[at + 1] < 60 else { return nil }
            let pixel = at / 4
            return CGPoint(x: CGFloat(pixel % image.width) - origin.x, y: CGFloat(pixel / image.width) - origin.y)
        }
    }
}
