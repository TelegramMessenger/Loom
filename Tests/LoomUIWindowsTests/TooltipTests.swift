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

final class TooltipTests: PixelTestCase {
    private enum Message {
        static let activate: UInt32 = 0x0006
        static let mouseMove: UInt32 = 0x0200
        static let mouseLeave: UInt32 = 0x02A3
    }

    private var window: LoomHostWindow!
    private var view: LoomView!

    override func tearDown() {
        window?.close()
        window = nil
        view = nil
        super.tearDown()
    }

    private func open(_ source: String) throws {
        window = try LoomHostWindow(title: "Loom", size: CGSize(width: 300, height: 200), thread: Self.thread)
        view = LoomView(document: try LoomCompiler.compile(source, trust: .app), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(origin: .zero, size: window.contentSize), trust: .app)
        window.contentView = view
        view.updateNow()
        LoomTransaction.flush()
    }

    private func openPage() throws {
        try open("""
        state first = "One"
        state shown = true
        VStack(spacing: 0, alignment: .leading) {
            Rect().frame(width: 100, height: 40).hidden(!shown).tooltip(first)
            Rect().frame(width: 100, height: 40).hidden(!shown).tooltip("Two & three\\n\\tfour")
            Rect().frame(width: 100, height: 40)
            Spacer()
        }.frame(width: 300, height: 200)
        """)
    }

    private func move(_ x: CGFloat, _ y: CGFloat) {
        window.sendEvent(LoomInputEvent(type: .mouseMoved, locationInWindow: CGPoint(x: x, y: y), timestamp: 0, window: window))
    }

    private func set(_ name: String, _ value: Value) {
        view.runtime.set(name, value)
        view.updateNow()
        LoomTransaction.flush()
    }

    func testThePointerPicksTheText() throws {
        try openPage()
        XCTAssertEqual(window.native.tooltip, "")
        move(50, 20)
        XCTAssertEqual(window.native.tooltip, "One")
        move(50, 60)
        XCTAssertEqual(window.native.tooltip, "Two & three\n\tfour")
        move(50, 100)
        XCTAssertEqual(window.native.tooltip, "")
        move(50, 20)
        window.sendEvent(LoomInputEvent(type: .mouseExited, locationInWindow: .zero, timestamp: 0, window: window))
        XCTAssertEqual(window.native.tooltip, "")
    }

    func testMovingInsideAnElementKeepsItsText() throws {
        try openPage()
        var shown: [String] = []
        window.showToolTip = { shown.append($0) }
        move(50, 20)
        move(60, 25)
        XCTAssertEqual(shown, ["One"])
        move(50, 100)
        move(50, 120)
        move(50, 20)
        XCTAssertEqual(shown, ["One", "", "One"])
    }

    func testChangedTextReplacesItInPlace() throws {
        try openPage()
        var shown: [String] = [], changed: [String] = []
        let show = window.showToolTip, change = window.changeToolTip
        window.showToolTip = { shown.append($0); show?($0) }
        window.changeToolTip = { changed.append($0); change?($0) }
        move(50, 20)
        set("first", .string("Uno"))
        XCTAssertEqual(window.native.tooltip, "Uno")
        move(51, 20)
        XCTAssertEqual(shown, ["One"])
        XCTAssertEqual(changed, ["Uno"])
        set("first", .string(""))
        XCTAssertEqual(window.native.tooltip, "")
    }

    func testAnElementThatGoesTakesItsTextAlong() throws {
        try openPage()
        move(50, 20)
        set("shown", .bool(false))
        XCTAssertEqual(window.native.tooltip, "")
        set("shown", .bool(true))
        move(50, 20)
        XCTAssertEqual(window.native.tooltip, "One")
        window.contentView = nil
        XCTAssertEqual(window.native.tooltip, "")
    }

    func testAKeyOrAnotherAppHidesIt() throws {
        try openPage()
        move(50, 20)
        window.sendEvent(LoomInputEvent(type: .keyDown, locationInWindow: .zero, timestamp: 0, window: window, keyCode: 0x7D))
        XCTAssertEqual(window.native.tooltip, "")
        move(50, 20)
        XCTAssertEqual(window.native.tooltip, "One")
        _ = try window.native.send(Message.activate, 0, 0)
        XCTAssertEqual(window.native.tooltip, "")
    }

    func testScrollingMovesTheText() throws {
        try open("""
        state rows = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]
        ScrollView {
            VStack(spacing: 0) { for i in rows key i { Rect().frame(height: 50).fillWidth().tooltip("row \\(i)") } }
        }.id("list").frame(width: 300, height: 200)
        """)
        move(50, 20)
        XCTAssertEqual(window.native.tooltip, "row 0")
        window.sendEvent(LoomInputEvent(type: .scrollWheel, locationInWindow: CGPoint(x: 50, y: 20), timestamp: 0, window: window, scrollingDeltaY: -100))
        view.updateNow()
        view.syncTooltips()
        XCTAssertEqual(window.native.tooltip, "row 2")
        window.sendEvent(LoomInputEvent(type: .scrollWheel, locationInWindow: CGPoint(x: 50, y: 20), timestamp: 0, window: window, scrollingDeltaY: -10))
        view.updateNow()
        view.syncTooltips()
        XCTAssertEqual(window.native.tooltip, "")
        move(50, 20)
        XCTAssertEqual(window.native.tooltip, "row 2")
    }

    func testAControlShowsItsElementsText() throws {
        try open("""
        state text = ""
        VStack(alignment: .leading) { TextField("Name", text: $text).id("name").frame(width: 200, height: 30).tooltip("Your name") }.frame(width: 300, height: 200)
        """)
        let field = try XCTUnwrap(view.element(id: "name").flatMap { view.editor(for: $0) })
        let middle = field.convert(CGPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil)
        move(middle.x, middle.y)
        XCTAssertEqual(window.native.tooltip, "Your name")
    }

    func testATokenShowsItsText() throws {
        try open("""
        state text = ""
        TokenField("Find", text: $text, tokens: [["id": 1, "title": "Alice"], ["id": 2, "title": "Bob"]]).id("to").frame(width: 280)
        """)
        let control = try XCTUnwrap(view.element(id: "to").flatMap { view.nativeControl(for: $0) } as? LoomTokenFieldControl)
        control.field.addTooltip(for: 2, text: "Not a member")
        func over(_ id: Int64) throws {
            let frame = control.field.convert(try XCTUnwrap(control.field.rect(forToken: id)), to: nil)
            move(frame.midX, frame.midY)
        }
        try over(1)
        XCTAssertEqual(window.native.tooltip, "")
        try over(2)
        XCTAssertEqual(window.native.tooltip, "Not a member")
    }

    func testAViewsOwnText() throws {
        window = try LoomHostWindow(title: "Loom", size: CGSize(width: 300, height: 200), thread: Self.thread)
        let outer = LoomPlatformView(frame: .zero), inner = LoomPlatformView(frame: CGRect(x: 10, y: 10, width: 50, height: 50))
        window.contentView = outer
        outer.addSubview(inner)
        outer.toolTip = "outer"
        move(20, 20)
        XCTAssertEqual(window.native.tooltip, "outer")
        inner.toolTip = "inner"
        move(21, 20)
        XCTAssertEqual(window.native.tooltip, "inner")
        inner.toolTip = "new"
        XCTAssertEqual(window.native.tooltip, "new")
        inner.removeFromSuperview()
        XCTAssertEqual(window.native.tooltip, "")
    }

    func testTheSystemsMouseMessages() throws {
        try openPage()
        let scale = window.backingScaleFactor
        _ = try window.native.send(Message.mouseMove, 0, Int64(50 * scale) | Int64(20 * scale) << 16)
        XCTAssertEqual(window.native.tooltip, "One")
        _ = try window.native.send(Message.mouseLeave, 0, 0)
        XCTAssertEqual(window.native.tooltip, "")
        window.close()
        XCTAssertEqual(window.native.tooltip, "")
    }
}
