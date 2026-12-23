import AppKit
import LoomCore
import XCTest
@testable import LoomUI

private final class HostedBox: LoomHostProvider {
    let box = NSView(frame: NSRect(x: 0, y: 0, width: 20, height: 10))
    var nativeHost: LoomHost { box }
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

private final class HostedDot: LoomLayerProvider {
    let dot = CALayer()
    weak var attachedHost: LoomHost?
    var nativeContent: LoomHostLayer { dot }
    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
    func attached(to host: LoomHost?) { attachedHost = host }
}

private final class FocusController: LoomController {
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 80, height: 20))
    override func firstResponder() -> LoomFocusTarget? { field }
}

final class HostTypesTests: XCTestCase {
    func testPortableProvidersFillTheAppKitRequirements() {
        let box = HostedBox(), dot = HostedDot(), host = NSView()
        let control: LoomNativeControl = box, hosted: LoomHostedLayer = dot
        XCTAssertTrue(control.view === box.box)
        XCTAssertTrue(hosted.layer === dot.dot)
        hosted.hosted(in: host)
        XCTAssertTrue(dot.attachedHost === host)
        hosted.hosted(in: nil)
        XCTAssertNil(dot.attachedHost)
    }

    func testWindowTakesAPortableFocusTarget() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 40), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let controller = FocusController()
        window.contentView?.addSubview(controller.field)
        XCTAssertFalse(window.hasTextResponder)
        XCTAssertTrue(window.makeFirstResponder(controller.firstResponder()))
        XCTAssertTrue(window.hasTextResponder)
    }

    func testChangesOfAViewWithoutALayerCallTheirCompletion() {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        var completed: [Bool] = []
        view._change(size: NSSize(width: 20, height: 30), animated: false) { completed.append($0) }
        view._change(size: NSSize(width: 40, height: 30), animated: true) { completed.append($0) }
        view._change(pos: NSPoint(x: 5, y: 6), animated: true) { completed.append($0) }
        XCTAssertNil(view.layer)
        XCTAssertEqual(completed, [true, true, true])
        XCTAssertEqual(view.frame.origin, NSPoint(x: 5, y: 6))
        XCTAssertEqual(view.frame.size, NSSize(width: 40, height: 30))
    }

    func testChangesOfALayerAnimateOnlyWhatChanges() throws {
        let view = NSView(frame: NSRect(x: 4, y: 6, width: 101, height: 40))
        view.wantsLayer = true
        let layer = try XCTUnwrap(view.layer)
        func values(_ key: String) -> (from: NSValue?, to: NSValue?) {
            let animation = layer.animation(forKey: key) as? CABasicAnimation
            return (animation?.fromValue as? NSValue, animation?.toValue as? NSValue)
        }
        view._change(size: NSSize(width: 101, height: 60), animated: true)
        XCTAssertEqual(values("bounds.size.height").from, NSNumber(value: 40))
        XCTAssertEqual(values("bounds.size.height").to, NSNumber(value: 60))
        XCTAssertNil(layer.animation(forKey: "bounds"))
        view._change(size: NSSize(width: 80, height: 60), animated: true)
        XCTAssertNil(layer.animation(forKey: "bounds.size.height"))
        XCTAssertEqual(values("bounds").to?.rectValue, NSRect(x: 0, y: 0, width: 80, height: 60))
        view._change(pos: NSPoint(x: 9, y: 6), animated: true)
        XCTAssertEqual(values("position").from?.pointValue, NSPoint(x: 4, y: 6))
        XCTAssertEqual(values("position").to?.pointValue, NSPoint(x: 9, y: 6))
        view._change(pos: NSPoint(x: 1, y: 6), animated: false)
        XCTAssertNil(layer.animation(forKey: "position"))
        layer.contentsScale = 2
        view.frame.size = NSSize(width: 101.5, height: 33)
        layer.animateScaleCenter(from: 1, to: 0.25, duration: 0.2, removeOnCompletion: true, timingFunction: .easeOut)
        let pivot = CATransform3DScale(CATransform3DMakeTranslation(50.5, 16.5, 0), 0.25, 0.25, 1)
        let shrunk = try XCTUnwrap(values("transform").to?.caTransform3DValue)
        XCTAssertTrue(CATransform3DEqualToTransform(shrunk, CATransform3DTranslate(pivot, -50.5, -16.5, 0)))
    }

    func testNamedTransitions() {
        XCTAssertFalse(ContainedViewLayoutTransition.named("linear", duration: nil).isAnimated)
        for (name, curve) in ["easeInOut": CAMediaTimingFunctionName.easeInEaseOut, "linear": .linear, "spring": .spring, "other": .easeOut] {
            XCTAssertEqual(ContainedViewLayoutTransition.named(name, duration: 0.3).timingFunction, curve)
            XCTAssertEqual(ContainedViewLayoutTransition.named(name, duration: 0.3).duration, 0.3)
        }
    }
}
