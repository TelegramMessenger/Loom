import AppKit
import LoomGeometry
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class MacKeyPluginTests: XCTestCase {
    private final class AppKitKeyPlugin: LoomViewPlugin {
        var downs: [UInt16] = []
        var ups: [UInt16] = []
        var natives: [NSEvent] = []
        func didRender(_ view: LoomView) {}
        func transform(for element: Element) -> CATransform3D? { nil }
        func mouseDown(_ view: LoomView, at point: CGPoint, event: NSEvent) -> Bool { false }
        func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { false }
        func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool { false }
        func detach(_ view: LoomView) {}
        func keyDown(_ view: LoomView, event: NSEvent) -> Bool {
            natives.append(event)
            downs.append(event.keyCode)
            return true
        }
        func keyUp(_ view: LoomView, event: NSEvent) -> Bool {
            ups.append(event.keyCode)
            return true
        }
    }

    private final class LoomKeyPlugin: LoomViewPlugin {
        var downs: [UInt16] = []
        var ups: [UInt16] = []
        func didRender(_ view: LoomView) {}
        func transform(for element: Element) -> CATransform3D? { nil }
        func mouseDown(_ view: LoomView, at point: CGPoint, event: NSEvent) -> Bool { false }
        func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { false }
        func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool { false }
        func detach(_ view: LoomView) {}
        func keyDown(_ view: LoomView, event: LoomKeyEvent) -> Bool {
            downs.append(event.keyCode)
            return true
        }
        func keyUp(_ view: LoomView, event: LoomKeyEvent) -> Bool {
            ups.append(event.keyCode)
            return true
        }
    }

    private final class SilentPlugin: LoomViewPlugin {
        func didRender(_ view: LoomView) {}
        func transform(for element: Element) -> CATransform3D? { nil }
        func mouseDown(_ view: LoomView, at point: CGPoint, event: NSEvent) -> Bool { false }
        func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { false }
        func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool { false }
        func detach(_ view: LoomView) {}
    }

    private func make() throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile("Text(\"keys\")"), frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        view.updateNow()
        return view
    }

    private func key(_ type: NSEvent.EventType, _ code: UInt16) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                       characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: code))
    }

    func testAPluginWithTheAppKitSignatureStillGetsKeys() throws {
        let view = try make()
        let plugin = AppKitKeyPlugin()
        view.plugins.append(plugin)
        let down = try key(.keyDown, 0)
        view.routeGameKey(down, down: true)
        view.routeGameKey(try key(.keyUp, 0), down: false)
        view.keyUp(with: try key(.keyUp, 1))
        XCTAssertEqual(plugin.downs, [0])
        XCTAssertEqual(plugin.ups, [0, 1])
        XCTAssertTrue(plugin.natives.first === down)
    }

    func testAPluginWithTheLoomSignatureGetsKeysFromAppKitAndFromCallers() throws {
        let view = try make()
        let plugin = LoomKeyPlugin()
        view.plugins.append(plugin)
        view.routeGameKey(try key(.keyDown, 0), down: true)
        view.keyUp(with: try key(.keyUp, 1))
        XCTAssertTrue(plugin.keyDown(view, event: try key(.keyDown, 2)))
        XCTAssertEqual(plugin.downs, [0, 2])
        XCTAssertEqual(plugin.ups, [1])
    }

    func testAPluginWithNeitherSignatureLeavesTheKey() throws {
        let view = try make()
        let plugin = SilentPlugin()
        XCTAssertFalse(plugin.keyDown(view, event: try key(.keyDown, 0)))
        XCTAssertFalse(plugin.keyUp(view, event: LoomKeyEvent(try key(.keyUp, 0))))
    }
}
