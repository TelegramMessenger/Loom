import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class SwipedRowPressTests: VisibleWindowTestCase {
    private static let source = """
    state rows = [1, 2, 3]
    state text = ""
    VStack(spacing: 0) {
        TextField("Search", text: $text).frame(height: 30).fillWidth().id("search")
        ScrollView {
            List(spacing: 0) {
                for r in rows key r {
                    Rect().fill(.card).frame(height: 62).fillWidth()
                        .reveal(trailing: [["id": "delete", "title": "Delete", "destructive": true]]) { emit("reveal", action) }
                }
            }
        }
    }.fillWidth().fillHeight()
    """
    private static var clock: UInt64 = 7_000_000_000_000

    private final class Emitted { var actions: [String] = [] }

    private func make() throws -> (LoomView, NSWindow, Emitted) {
        let window = makeWindow(frame: NSRect(x: 0, y: 0, width: 400, height: 330))
        let view = try loomView(Self.source, width: 400, height: 330)
        window.contentView = view
        view.updateNow()
        let emitted = Emitted()
        view.onEmit = { [weak emitted] name, args in
            if name == "reveal" { emitted?.actions.append(args.first?.asString ?? "") }
        }
        return (view, window, emitted)
    }

    private func openFirstRow(_ view: LoomView) {
        let row = CGPoint(x: 200, y: 61)
        func wheel(_ finger: CGFloat, _ phase: Int64) {
            Self.clock += 16_000_000
            view.scrollWheel(with: fingerWheel(finger, phase: phase, at: Self.clock), at: row)
        }
        wheel(0, 1)
        for _ in 0..<3 { wheel(-30, 2) }
        wheel(0, 4)
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        view.updateNow()
        Self.clock += 10_000_000_000
    }

    private func click(_ view: LoomView, at point: CGPoint) throws {
        let window = try XCTUnwrap(view.window)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
            if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
        }
        view.updateNow()
    }

    func testDeleteRunsOnTheFirstClickWhileAFieldHasTheFocus() throws {
        let (view, window, emitted) = try make()
        defer { window.close() }
        XCTAssertTrue(view.focusField(id: "search"))
        let typing = window.firstResponder
        openFirstRow(view)
        XCTAssertTrue(view.isRevealOpen)
        try click(view, at: CGPoint(x: 362, y: 61))
        XCTAssertEqual(emitted.actions, ["delete"])
        XCTAssertTrue(window.firstResponder === typing, "the field keeps the focus")
    }

    func testAClickElsewhereOnlyClosesTheOpenRow() throws {
        let (view, window, emitted) = try make()
        defer { window.close() }
        XCTAssertTrue(view.focusField(id: "search"))
        openFirstRow(view)
        XCTAssertTrue(view.isRevealOpen)
        try click(view, at: CGPoint(x: 100, y: 280))
        XCTAssertEqual(emitted.actions, [])
        XCTAssertFalse(view.isRevealOpen)
    }
}
