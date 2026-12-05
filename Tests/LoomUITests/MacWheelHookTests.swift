import AppKit
import LoomGeometry
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class MacWheelHookTests: XCTestCase {
    private final class WheelPlugin: LoomViewPlugin {
        var received: [NSEvent] = []
        func didRender(_ view: LoomView) {}
        func transform(for element: Element) -> CATransform3D? { nil }
        func mouseDown(_ view: LoomView, at point: CGPoint, event: NSEvent) -> Bool { false }
        func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { false }
        func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool { false }
        func detach(_ view: LoomView) {}
        func scrollWheel(_ view: LoomView, at point: CGPoint, event: NSEvent) -> Bool {
            received.append(event)
            return true
        }
    }

    private func make() throws -> (LoomView, Element) {
        let source = "ScrollView { Rect().frame(height: 1000).fillWidth() }"
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        view.updateNow()
        return (view, try XCTUnwrap(view.firstScroll()))
    }

    private func wheel(dy: Int32) throws -> NSEvent {
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0))
        return try XCTUnwrap(NSEvent(cgEvent: cg))
    }

    func testAPluginWheelHandlerGetsTheAppKitEvent() throws {
        let (view, page) = try make()
        let plugin = WheelPlugin()
        view.plugins.append(plugin)
        let event = try wheel(dy: -40)
        view.scrollWheel(with: event, at: CGPoint(x: 150, y: 200))
        XCTAssertEqual(plugin.received.count, 1)
        XCTAssertTrue(plugin.received.first === event)
        XCTAssertEqual(page.scrollOffset.y, 0)
    }

    func testShouldScrollGetsTheAppKitEventAndCanRefuseIt() throws {
        let (view, page) = try make()
        let event = try wheel(dy: -40)
        var received: [NSEvent] = []
        view.shouldScroll = { received.append($0); return false }
        view.scrollWheel(with: event, at: CGPoint(x: 150, y: 200))
        XCTAssertTrue(received.first === event)
        XCTAssertEqual(page.scrollOffset.y, 0)
        view.shouldScroll = { _ in true }
        view.scrollWheel(with: event, at: CGPoint(x: 150, y: 200))
        XCTAssertEqual(page.scrollOffset.y, 40)
    }
}
