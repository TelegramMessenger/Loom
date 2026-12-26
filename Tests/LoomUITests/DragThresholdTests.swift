import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class DragThresholdTests: LoomUITestCase {
    func makeView(threshold: CGFloat? = nil, handlesDrag: Bool = true) throws -> LoomView {
        let dragHandler = handlesDrag ? ".onDrag { if ended { ends += 1 } else { drags += 1 } }" : ""
        let view = try loomView("""
        state drags = 0
        state ends = 0
        state taps = 0
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 80, height: 60).margin(leading: 100, top: 50)
                .onTap { taps += 1 }
                \(dragHandler)
                .id("handle")
        }
        """, width: 400, height: 300, encoded: true)
        if let threshold { view.dragThreshold = threshold }
        return shown(view)
    }

    private func press(_ view: LoomView, from a: CGPoint, to b: CGPoint) {
        view.mouseDown(with: event(view, .leftMouseDown, a))
        view.mouseDragged(with: event(view, .leftMouseDragged, b))
        view.mouseUp(with: event(view, .leftMouseUp, b))
    }

    func testTheDefaultThresholdKeepsSmallMovesAsTaps() throws {
        let view = try makeView()
        XCTAssertEqual(view.dragThreshold, 3)
        press(view, from: CGPoint(x: 130, y: 70), to: CGPoint(x: 132, y: 70))
        XCTAssertEqual(integer(view, "drags"), 0)
        XCTAssertEqual(integer(view, "ends"), 0)
        XCTAssertEqual(integer(view, "taps"), 1)
        press(view, from: CGPoint(x: 130, y: 70), to: CGPoint(x: 133, y: 70))
        XCTAssertEqual(integer(view, "drags"), 1)
        XCTAssertEqual(integer(view, "ends"), 1)
        XCTAssertEqual(integer(view, "taps"), 1)
    }

    func testPlainTapDoesNotActivateAfterDraggingBackToThePressPoint() throws {
        let view = try makeView(handlesDrag: false)
        let start = CGPoint(x: 130, y: 70)
        press(view, from: start, to: CGPoint(x: 132, y: 70))
        XCTAssertEqual(integer(view, "taps"), 1)

        view.mouseDown(with: event(view, .leftMouseDown, start))
        view.mouseDragged(with: event(view, .leftMouseDragged, CGPoint(x: 142, y: 70)))
        view.mouseDragged(with: event(view, .leftMouseDragged, start))
        view.mouseUp(with: event(view, .leftMouseUp, start))
        XCTAssertEqual(integer(view, "taps"), 1)

        view.mouseDown(with: event(view, .leftMouseDown, start))
        view.mouseUp(with: event(view, .leftMouseUp, start))
        XCTAssertEqual(integer(view, "taps"), 2)
    }

    func testWindowMovingBackToItsOriginalPositionCancelsTheTap() throws {
        let view = try makeView(handlesDrag: false)
        let window = try XCTUnwrap(view.window)
        let origin = window.frame.origin
        let start = CGPoint(x: 130, y: 70)
        view.mouseDown(with: event(view, .leftMouseDown, start))
        window.setFrameOrigin(CGPoint(x: origin.x + 50, y: origin.y))
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: window)
        window.setFrameOrigin(origin)
        view.mouseUp(with: event(view, .leftMouseUp, start))
        XCTAssertEqual(integer(view, "taps"), 0)
    }

    func testAZeroThresholdDragsFromTheFirstMovedPixel() throws {
        let view = try makeView(threshold: 0)
        press(view, from: CGPoint(x: 130, y: 70), to: CGPoint(x: 131, y: 70))
        XCTAssertEqual(integer(view, "drags"), 1)
        XCTAssertEqual(integer(view, "ends"), 1)
        XCTAssertEqual(integer(view, "taps"), 0, "a drag never taps")
    }

    func testAZeroThresholdIgnoresADragEventThatDidNotMove() throws {
        let view = try makeView(threshold: 0)
        view.gestureMouseDown(CGPoint(x: 130, y: 70))
        XCTAssertFalse(view.gestureMouseDragged(CGPoint(x: 130, y: 70)))
        XCTAssertFalse(view.gestureMouseUp(CGPoint(x: 130, y: 70)))
        XCTAssertEqual(integer(view, "drags"), 0)
        XCTAssertEqual(integer(view, "ends"), 0)
    }

    func testZeroThresholdHandlesADisplacedReleaseWithoutADragEvent() throws {
        let view = try makeView(threshold: 0)
        let press = CGPoint(x: 130, y: 70)
        let release = CGPoint(x: 130, y: 71)
        view.mouseDown(with: event(view, .leftMouseDown, press))
        XCTAssertTrue(view.renderer.pressTarget === view.element(withId: "handle"))
        view.mouseUp(with: event(view, .leftMouseUp, release))
        XCTAssertNil(view.renderer.pressTarget)
        XCTAssertEqual(integer(view, "drags"), 0)
        XCTAssertEqual(integer(view, "ends"), 1)
        XCTAssertEqual(integer(view, "taps"), 0)

        view.mouseDown(with: event(view, .leftMouseDown, press))
        view.mouseUp(with: event(view, .leftMouseUp, press))
        XCTAssertEqual(integer(view, "drags"), 0)
        XCTAssertEqual(integer(view, "ends"), 1)
        XCTAssertEqual(integer(view, "taps"), 1)
    }

    func testDefaultThresholdDoesNotStartADragOnRelease() throws {
        let view = try makeView()
        let press = CGPoint(x: 130, y: 70)
        let release = CGPoint(x: 140, y: 70)
        view.mouseDown(with: event(view, .leftMouseDown, press))
        view.mouseUp(with: event(view, .leftMouseUp, release))
        XCTAssertEqual(integer(view, "drags"), 0)
        XCTAssertEqual(integer(view, "ends"), 0)
        XCTAssertEqual(integer(view, "taps"), 1)
    }

    func testALargerThresholdWaitsLonger() throws {
        let view = try makeView(threshold: 10)
        press(view, from: CGPoint(x: 130, y: 70), to: CGPoint(x: 136, y: 76))
        XCTAssertEqual(integer(view, "drags"), 0)
        XCTAssertEqual(integer(view, "taps"), 1)
        press(view, from: CGPoint(x: 130, y: 70), to: CGPoint(x: 140, y: 70))
        XCTAssertEqual(integer(view, "drags"), 1)
        XCTAssertEqual(integer(view, "taps"), 1)
    }
}
