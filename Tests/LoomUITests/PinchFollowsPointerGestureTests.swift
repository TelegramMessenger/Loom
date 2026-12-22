import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class PinchFollowsPointerGestureTests: XCTestCase {
    var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
    }

    private func makeView(handler: String = ".onDrag { drags += 1 }") throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile("""
        state scale = 1.0
        state angle = 0.0
        state ends = 0
        state otherScale = 1.0
        state drags = 0
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 80, height: 60).margin(leading: 20, top: 50)
                .onMagnify { scale = scale * (1.0 + magnification); if ended { ends += 1 } }
                .onRotate { angle = angle + degrees; if ended { ends += 1 } }
                \(handler)
                .id("sticker")
            Rect().frame(width: 120, height: 60).margin(leading: 200, top: 50)
                .onMagnify { otherScale = otherScale * (1.0 + magnification) }
                .id("other")
        }
        """).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300))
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

    private func double(_ view: LoomView, _ name: String) -> Double { view.runtime.value(of: name)?.asDouble ?? -1 }

    func testAPinchDuringADragReachesTheDraggedViewAnywhereInTheWindow() throws {
        let view = try makeView()
        view.mouseDown(with: event(view, .leftMouseDown, CGPoint(x: 50, y: 80)))
        view.mouseDragged(with: event(view, .leftMouseDragged, CGPoint(x: 250, y: 80)))
        XCTAssertNotNil(view.gestures.pinchMonitor)
        let away = CGPoint(x: 250, y: 80)
        XCTAssertTrue(view.gestureMagnify(at: away, phase: .began, magnification: 1))
        XCTAssertTrue(view.gestureMagnify(at: away, phase: .ended, magnification: 0))
        XCTAssertTrue(view.gestureRotate(at: away, phase: .began, degrees: 30))
        XCTAssertTrue(view.gestureRotate(at: away, phase: .ended, degrees: 0))
        XCTAssertEqual(double(view, "scale"), 2, accuracy: 0.0001)
        XCTAssertEqual(double(view, "angle"), 30, accuracy: 0.0001)
        XCTAssertEqual(double(view, "otherScale"), 1, accuracy: 0.0001)
        XCTAssertEqual(view.runtime.value(of: "ends")?.asInt, 2)
        view.mouseUp(with: event(view, .leftMouseUp, away))
        XCTAssertNil(view.gestures.pinchMonitor)
    }

    func testAPressAlsoOwnsThePinch() throws {
        let view = try makeView(handler: ".onPress { }")
        view.mouseDown(with: event(view, .leftMouseDown, CGPoint(x: 50, y: 80)))
        XCTAssertTrue(view.gestureMagnify(at: CGPoint(x: 250, y: 80), phase: .began, magnification: 1))
        XCTAssertEqual(double(view, "scale"), 2, accuracy: 0.0001)
        view.mouseUp(with: event(view, .leftMouseUp, CGPoint(x: 50, y: 80)))
    }

    func testWithoutAnActiveGestureThePinchHitTestsAsBefore() throws {
        let view = try makeView()
        XCTAssertTrue(view.gestureMagnify(at: CGPoint(x: 250, y: 80), phase: .began, magnification: 1))
        XCTAssertEqual(double(view, "otherScale"), 2, accuracy: 0.0001)
        XCTAssertEqual(double(view, "scale"), 1, accuracy: 0.0001)
        XCTAssertNil(view.gestures.pinchMonitor)
    }
}
