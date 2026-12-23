import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class LazyDragKeyTests: XCTestCase {
    var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
    }

    private func makeView() throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile("""
        state items = map(range(0, 300), i => ["id": i, "v": 0])
        state moves = []
        state ends = []
        state pressUps = []
        state pressDowns = 0
        ScrollView {
            LazyGrid(columns: 3, spacing: 2, cellHeight: 60) {
                for it in items key it.id {
                    Rect().fillWidth().frame(height: 60)
                        .onPress { if pressed { pressDowns += 1 } else { pressUps = pressUps + [it.v] } }
                        .onDrag { if ended { ends = ends + [[it.v, dx, dy]] } else { moves = moves + [it.v] } }
                        .id("tile-\\(it.id)")
                }
            }
        }.frame(width: 300, height: 300)
        """).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func event(_ view: LoomView, _ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private func list(_ view: LoomView, _ name: String) -> [Value] {
        if case let .list(items)? = view.runtime.value(of: name) { return items }
        return []
    }

    private func recycleFirstRow(_ view: LoomView) throws {
        let grid = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let before = try XCTUnwrap(grid.lazyRows?[0])
        view.runtime.unrealize(grid, row: 0)
        XCTAssertTrue(view.runtime.realize(grid, row: 200) === before)
        view.updateNow()
        let after = try XCTUnwrap(view.runtime.realize(grid, row: 0))
        XCTAssertFalse(after === before)
        view.updateNow()
        XCTAssertNotNil(after.parent)
    }

    func testMovesAndOneEndReachTheRecreatedItemWithTheSameKey() throws {
        let view = try makeView()
        view.mouseDown(with: event(view, .leftMouseDown, CGPoint(x: 20, y: 20)))
        view.mouseDragged(with: event(view, .leftMouseDragged, CGPoint(x: 40, y: 20)))
        try recycleFirstRow(view)
        view.runtime.set("items", .list((0..<300).map { .record(["id": .int($0), "v": .int(1)]) }))
        view.updateNow()
        view.mouseDragged(with: event(view, .leftMouseDragged, CGPoint(x: 60, y: 30)))
        view.mouseDragged(with: event(view, .leftMouseDragged, CGPoint(x: 80, y: 40)))
        view.mouseUp(with: event(view, .leftMouseUp, CGPoint(x: 80, y: 40)))
        XCTAssertEqual(list(view, "moves"), [.int(0), .int(1), .int(1)])
        XCTAssertEqual(list(view, "ends"), [.list([.int(1), .double(60), .double(20)])])
        XCTAssertEqual(list(view, "pressUps"), [.int(1)])
        XCTAssertEqual(view.runtime.value(of: "pressDowns")?.asInt, 1)
    }

    func testTheOriginalHandlerFinishesWhenTheKeyIsGone() throws {
        let view = try makeView()
        view.mouseDown(with: event(view, .leftMouseDown, CGPoint(x: 20, y: 20)))
        view.mouseDragged(with: event(view, .leftMouseDragged, CGPoint(x: 40, y: 20)))
        view.runtime.set("items", .list((1..<300).map { .record(["id": .int($0), "v": .int(1)]) }))
        view.updateNow()
        view.mouseDragged(with: event(view, .leftMouseDragged, CGPoint(x: 60, y: 20)))
        view.mouseUp(with: event(view, .leftMouseUp, CGPoint(x: 60, y: 20)))
        XCTAssertEqual(list(view, "moves"), [.int(0), .int(0)])
        XCTAssertEqual(list(view, "ends").count, 1)
        XCTAssertEqual(list(view, "pressUps"), [.int(0)])
    }
}
