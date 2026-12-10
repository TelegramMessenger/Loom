import Foundation
import XCTest
import LoomCompiler
import LoomCore
import LoomGeometry
import LoomPlatform
@testable import LoomUI
@testable import LoomUICore
@testable import LoomUIWindows

final class TextSelectionTests: PixelTestCase {
    private var windows: [LoomHostWindow] = []
    private var clipboard = "before"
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
        let window = try LoomHostWindow(title: "Loom", size: CGSize(width: 400, height: 200), thread: Self.thread)
        windows.append(window)
        let document = try LoomCompiler.compile(source, trust: .app)
        let view = LoomView(document: document, frame: CGRect(origin: .zero, size: window.contentSize), trust: .app)
        window.contentView = view
        window.isKeyWindow = true
        view.updateNow()
        return (window, view)
    }

    private let text = """
    VStack(alignment: .leading, spacing: 20) {
        Text("one two three\\nfour five").font(size: 16).selectable().id("body")
        Text("plain").font(size: 16).id("plain")
    }
    """

    private func frame(_ view: LoomView, _ id: String = "body") throws -> CGRect {
        view.renderedFrame(try XCTUnwrap(view.element(id: id)))
    }

    private func mouse(_ window: LoomHostWindow, _ type: LoomInputEvent.EventType, _ point: CGPoint, clicks: Int = 1, _ modifiers: LoomInputEvent.ModifierFlags = []) {
        window.sendEvent(LoomInputEvent(type: type, locationInWindow: point, timestamp: 0, window: window, clickCount: clicks, modifierFlags: modifiers))
    }

    private func click(_ window: LoomHostWindow, _ point: CGPoint, clicks: Int) {
        for count in 1...clicks {
            mouse(window, .leftMouseDown, point, clicks: count)
            mouse(window, .leftMouseUp, point, clicks: count)
        }
    }

    private func press(_ window: LoomHostWindow, _ code: UInt16, _ letter: String, _ modifiers: LoomInputEvent.ModifierFlags) {
        window.sendEvent(LoomInputEvent(type: .keyDown, locationInWindow: .zero, timestamp: 0, window: window, modifierFlags: modifiers, keyCode: code, characters: letter, charactersIgnoringModifiers: letter))
    }

    private func copy(_ window: LoomHostWindow) {
        press(window, 0xFFFF, "c", .command)
    }

    func testADragSelectsTextToCopy() throws {
        let (window, view) = try page(text)
        let frame = try frame(view)
        let row = frame.minY + frame.height / 4
        mouse(window, .leftMouseDown, CGPoint(x: frame.minX + 1, y: row))
        mouse(window, .leftMouseDragged, CGPoint(x: frame.maxX - 1, y: row))
        mouse(window, .leftMouseUp, CGPoint(x: frame.maxX - 1, y: row))
        XCTAssertEqual(view.selectedText, "one two three")
        let layer = try XCTUnwrap(view.element(id: "body")?.renderObject as? TextLayer)
        XCTAssertNotNil(layer.selection)
        copy(window)
        XCTAssertEqual(clipboard, "one two three")
    }

    func testClicksSelectAWordThenAParagraph() throws {
        let (window, view) = try page(text)
        let frame = try frame(view)
        let point = CGPoint(x: frame.minX + 4, y: frame.minY + frame.height * 3 / 4)
        click(window, point, clicks: 2)
        XCTAssertEqual(view.selectedText, "four")
        press(window, 0x72, "", .command)
        XCTAssertEqual(clipboard, "four")
        click(window, point, clicks: 3)
        XCTAssertEqual(view.selectedText, "four five")
        copy(window)
        XCTAssertEqual(clipboard, "four five")
    }

    func testWithoutASelectionNothingIsCopied() throws {
        let (window, view) = try page(text)
        let frame = try frame(view), plain = try self.frame(view, "plain")
        copy(window)
        XCTAssertEqual(clipboard, "before")
        click(window, CGPoint(x: frame.minX + 4, y: frame.minY + 8), clicks: 2)
        XCTAssertEqual(view.selectedText, "one")
        press(window, 0xFFFF, "c", [.command, .shift])
        press(window, 0xFFFF, "c", [])
        XCTAssertEqual(clipboard, "before")
        click(window, CGPoint(x: plain.midX, y: plain.midY), clicks: 1)
        XCTAssertNil(view.selectedText)
        copy(window)
        XCTAssertEqual(clipboard, "before")
    }

    func testLinesAreCopiedAsWindowsWritesThem() throws {
        let (window, view) = try page(text)
        view.setTextSelection(view.element(id: "body"), NSRange(location: 4, length: 14))
        copy(window)
        XCTAssertEqual(clipboard, "two three\r\nfour")
    }

    func testTheHostCanCopyInstead() throws {
        let (window, view) = try page(text)
        var copied: [String] = []
        view.copyText = { text in
            copied.append(text)
            return text == "one"
        }
        view.setTextSelection(view.element(id: "body"), NSRange(location: 0, length: 3))
        copy(window)
        XCTAssertEqual(clipboard, "before")
        view.setTextSelection(view.element(id: "body"), NSRange(location: 4, length: 3))
        copy(window)
        XCTAssertEqual(clipboard, "two")
        XCTAssertEqual(copied, ["one", "two"])
    }
}
