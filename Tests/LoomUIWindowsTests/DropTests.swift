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

final class DropTests: PixelTestCase {
    private var windows: [LoomHostWindow] = []

    override func tearDown() {
        for window in windows { window.close() }
        windows = []
        super.tearDown()
    }

    private let copied: UInt32 = 1

    private func page(_ source: String, trust: LoomTrust = .app) throws -> (window: LoomHostWindow, view: LoomView) {
        let window = try LoomHostWindow(title: "Loom", size: CGSize(width: 300, height: 200), thread: Self.thread)
        windows.append(window)
        let document = try LoomCompiler.compile(source, trust: trust)
        let view = LoomView(document: document, frame: CGRect(origin: .zero, size: window.contentSize), trust: trust)
        window.contentView = view
        window.isKeyWindow = true
        view.updateNow()
        return (window, view)
    }

    private let card = """
    state over = false
    state seen = ""
    state paths = ""
    state dropped = ""
    VStack {
        Rect().fill(.red).frame(width: 100, height: 80).id("card")
            .dropKinds("files,text")
            .onDropHover { over = hovering; seen = join(kinds, ",") }
            .onDrop { paths = join(files, "|"); dropped = text }
        Spacer()
    }.fillWidth().fillHeight()
    """

    private func center(_ view: LoomView, _ id: String) throws -> CGPoint {
        let frame = view.renderedFrame(try XCTUnwrap(view.element(id: id)))
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    private func send(_ window: LoomHostWindow, _ action: DropAction, _ point: CGPoint = .zero, files: String = "", text: String = "") throws -> UInt32 {
        try WindowDropProbe.send(XCTUnwrap(window.drops), action, files, text, Float(point.x), Float(point.y))
    }

    private func state(_ view: LoomView, _ name: String) -> Value? {
        view.updateNow()
        return view.runtime.value(of: name)
    }

    func testFilesAreDroppedOnTheElementUnderThePointer() throws {
        let (window, view) = try page(card)
        let point = try center(view, "card")
        let files = "C:\\one.txt\nC:\\f\u{F6}lder\\two.png"
        XCTAssertEqual(try send(window, .entered, CGPoint(x: 290, y: 190), files: files), 0)
        XCTAssertEqual(state(view, "over"), .bool(false))
        XCTAssertEqual(try send(window, .moved, point), copied)
        XCTAssertEqual(state(view, "over"), .bool(true))
        XCTAssertEqual(state(view, "seen")?.asString, "files")
        XCTAssertEqual(try send(window, .moved, CGPoint(x: 290, y: 190)), 0)
        XCTAssertEqual(state(view, "over"), .bool(false))
        XCTAssertEqual(try send(window, .moved, point), copied)
        XCTAssertEqual(try send(window, .dropped, point), copied)
        XCTAssertEqual(state(view, "paths")?.asString, files.replacingOccurrences(of: "\n", with: "|"))
        XCTAssertEqual(state(view, "over"), .bool(false))
        XCTAssertNil(view.dropSession)
    }

    func testADragThatLeavesDropsNothing() throws {
        let (window, view) = try page(card)
        let point = try center(view, "card")
        XCTAssertEqual(try send(window, .entered, point, text: "words"), copied)
        XCTAssertEqual(state(view, "over"), .bool(true))
        XCTAssertEqual(state(view, "seen")?.asString, "text")
        _ = try send(window, .left)
        XCTAssertEqual(state(view, "over"), .bool(false))
        XCTAssertEqual(try send(window, .dropped, point), 0)
        XCTAssertEqual(state(view, "dropped")?.asString, "")
    }

    func testAKindTheElementDoesNotTakeIsRefused() throws {
        let (window, view) = try page(card.replacingOccurrences(of: "files,text", with: "files"))
        let point = try center(view, "card")
        XCTAssertEqual(try send(window, .entered, point, text: "words"), 0)
        XCTAssertEqual(state(view, "over"), .bool(false))
        XCTAssertEqual(try send(window, .dropped, point), 0)
    }

    func testTextIsDroppedWhereThePointerIsInAField() throws {
        let (window, view) = try page("""
        state draft = "mmmm"
        TextField("", text: $draft).font(size: 16).frame(width: 200, height: 40).id("field")
        """)
        let field = try XCTUnwrap(view.textField(for: XCTUnwrap(view.element(id: "field"))))
        let text = LoomTextLine("mm", style: LoomTextStyle(font: field.font!))
        let point = field.convert(CGPoint(x: text.width + 1, y: field.bounds.midY), to: nil)
        XCTAssertTrue(field.caret.isHidden)
        XCTAssertEqual(try send(window, .entered, point, text: "-a\r\nb-"), copied)
        XCTAssertFalse(field.caret.isHidden)
        XCTAssertEqual(field.caretFrame.minX, text.width, accuracy: 1)
        _ = try send(window, .left)
        XCTAssertTrue(field.caret.isHidden)
        XCTAssertEqual(try send(window, .entered, point, text: "-a\r\nb-"), copied)
        XCTAssertEqual(try send(window, .dropped, point), copied)
        XCTAssertEqual(state(view, "draft")?.asString, "mm-a b-mm")
        XCTAssertTrue(field.isEditing)
        XCTAssertEqual(field.editor.head, 7)
        XCTAssertEqual(try send(window, .entered, point, files: "C:\\one.txt"), 0)
    }

    func testAClosedWindowTakesNoDrop() throws {
        let (window, view) = try page(card)
        let point = try center(view, "card")
        let drops = try XCTUnwrap(window.drops)
        XCTAssertEqual(try send(window, .entered, point, text: "words"), copied)
        window.close()
        XCTAssertNil(window.drops)
        XCTAssertEqual(try WindowDropProbe.send(drops, .dropped, "", "", 1, 1), 0)
    }

    func testAPageWithNothingToDropOnIsNotATarget() throws {
        let (window, _) = try page("Text(\"plain\")")
        XCTAssertNil(window.drops)
    }
}
