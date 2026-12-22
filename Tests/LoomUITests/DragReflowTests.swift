import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

@MainActor final class DragReflowTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(anchor: String) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile("""
        state side = 300
        state base = 300
        state items = []
        HStack(spacing: 0) {
            ScrollView(anchor: "\(anchor)") {
                List(spacing: 0) {
                    for item in items key item.id {
                        VStack(spacing: 3) {
                            Text(item.text).font(size: 13).fillWidth()
                            if item.id % 3 == 0 { Rect().fill(.accent).fillWidth().aspect(1.37) }
                        }.fillWidth().padding(8)
                    }
                }
            }.frame(width: side).fillHeight().id("list")
            Rect().fill(.separator).frame(width: 6).fillHeight().onDrag { if began { base = side }; side = clamp(base + dx, 120, 500) }.id("divider")
            Rect().grow().fillHeight()
        }.fillWidth().fillHeight()
        """), initialState: ["items": .list((0 ..< 200).map { i in
            .record(["id": .int(i), "text": .string("Row \(i) " + String(repeating: "wraps in a narrow list ", count: 1 + i % 7))])
        })], frame: NSRect(x: 0, y: 0, width: 700, height: 480))
        view.lazyKeep = 4
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func list(_ view: LoomView) throws -> (scroll: Element, rows: Element) {
        (try XCTUnwrap(view.element(id: "list")), try XCTUnwrap(view.runtime.lazyForEaches.first))
    }

    private func visibleRows(_ view: LoomView) throws -> [Int: CGRect] {
        let (scroll, rows) = try list(view)
        var shown: [Int: CGRect] = [:]
        for row in rows.children {
            guard let i = row.locals.last?.asInt, let text = row.layoutChildren.first else { continue }
            let y = text.frame.minY - scroll.scrollOffset.y
            if y < scroll.frame.height, y + text.frame.height > 0 { shown[i] = CGRect(x: text.frame.minX, y: y, width: text.frame.width, height: text.frame.height) }
        }
        return shown
    }

    private func assertSameRows(_ a: LoomView, _ b: LoomView, _ message: String) throws {
        let x = try visibleRows(a), y = try visibleRows(b)
        XCTAssertFalse(x.isEmpty, message)
        XCTAssertEqual(Set(x.keys), Set(y.keys), message)
        for (i, frame) in x {
            guard let other = y[i] else { continue }
            XCTAssertEqual(frame.minY, other.minY, accuracy: 0.001, "\(message) row \(i)")
            XCTAssertEqual(frame.height, other.height, accuracy: 0.001, "\(message) row \(i)")
            XCTAssertEqual(frame.width, other.width, accuracy: 0.001, "\(message) row \(i)")
        }
    }

    private func pair(anchor: String) throws -> (dragged: LoomView, plain: LoomView) {
        let pair = (dragged: try makeView(anchor: anchor), plain: try makeView(anchor: anchor))
        for view in [pair.dragged, pair.plain] {
            let scroll = try list(view).scroll
            for _ in 0 ..< 10 { view.scroll(scroll, by: anchor == "bottom" ? -200 : 200) }
        }
        try assertSameRows(pair.dragged, pair.plain, "before the drag")
        return pair
    }

    private func widen(_ view: LoomView, to side: Int) {
        view.runtime.set("side", .int(side))
        view.updateNow()
    }

    private func checkDrag(anchor: String) throws {
        let (dragged, plain) = try pair(anchor: anchor)
        let start = CGPoint(x: 303, y: 200)
        dragged.gestureMouseDown(start)
        var deferred = false
        let before = (dragged: dragged.layoutEngine.measureCount, plain: plain.layoutEngine.measureCount)
        for side in [320, 380, 460, 400, 300, 220, 120, 500, 480, 120, 330] {
            XCTAssertTrue(dragged.gestureMouseDragged(CGPoint(x: start.x + CGFloat(side - 300), y: 200)))
            widen(plain, to: side)
            deferred = deferred || dragged.layoutEngine.hasDeferredResize
            try assertSameRows(dragged, plain, "\(anchor) at \(side)")
        }
        XCTAssertTrue(deferred, "rows outside the viewport wait for the end of the drag")
        XCTAssertLessThan(dragged.layoutEngine.measureCount - before.dragged, (plain.layoutEngine.measureCount - before.plain) * 3 / 4)
        _ = dragged.gestureMouseUp(CGPoint(x: start.x + 30, y: 200))
        dragged.updateIfPending()
        XCTAssertFalse(dragged.layoutEngine.visibleReflowOnly)
        XCTAssertFalse(dragged.layoutEngine.hasDeferredResize)
        try assertSameRows(dragged, plain, "\(anchor) after the drag")
        for row in try list(dragged).rows.children { XCTAssertEqual(row.layoutChildren.first?.frame.width, 330) }
    }

    func testDividerDragKeepsVisibleRowsExactInATopList() throws { try checkDrag(anchor: "top") }

    func testDividerDragKeepsVisibleRowsExactInABottomList() throws { try checkDrag(anchor: "bottom") }

    func testScrollDuringADividerDragShowsRowsAtTheNewWidth() throws {
        let (dragged, plain) = try pair(anchor: "top")
        dragged.gestureMouseDown(CGPoint(x: 303, y: 200))
        XCTAssertTrue(dragged.gestureMouseDragged(CGPoint(x: 183, y: 200)))
        widen(plain, to: 180)
        XCTAssertTrue(dragged.layoutEngine.hasDeferredResize)
        for view in [dragged, plain] { view.scroll(try list(view).scroll, by: 400) }
        XCTAssertFalse(dragged.layoutEngine.hasDeferredResize)
        try assertSameRows(dragged, plain, "after a scroll")
    }

    func testCancelledDividerDragSettlesEveryRow() throws {
        let (dragged, _) = try pair(anchor: "top")
        dragged.gestureMouseDown(CGPoint(x: 303, y: 200))
        XCTAssertTrue(dragged.gestureMouseDragged(CGPoint(x: 183, y: 200)))
        XCTAssertTrue(dragged.layoutEngine.hasDeferredResize)
        dragged.openingPressDidFinish(at: nil)
        XCTAssertFalse(dragged.layoutEngine.hasDeferredResize)
        for row in try list(dragged).rows.children { XCTAssertEqual(row.layoutChildren.first?.frame.width, 180) }
    }
}
