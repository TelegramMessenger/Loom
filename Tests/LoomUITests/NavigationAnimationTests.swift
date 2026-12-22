import AppKit
import LoomNavigation
import XCTest

@MainActor final class NavigationAnimationTests: XCTestCase {
    private func page() throws -> (NSView, CALayer) {
        let view = NSView(frame: NSRect(x: 30, y: 12, width: 320, height: 200))
        view.wantsLayer = true
        return (view, try XCTUnwrap(view.layer))
    }

    func testImmediateMoveClearsOnlyPositionAndCompletesSynchronously() throws {
        let (view, layer) = try page()
        LoomNavigationStage.move(view, to: 80, duration: 1, curve: .linear)
        LoomNavigationStage.fade(view, to: 0.25, duration: 1, curve: .linear)
        XCTAssertNotNil(layer.animation(forKey: "position"))

        var results: [Bool] = []
        LoomNavigationStage.move(view, to: -40, duration: 1, animated: false) { results.append($0) }

        XCTAssertEqual(results, [true])
        XCTAssertEqual(view.frame.origin, NSPoint(x: -40, y: 12))
        XCTAssertNil(layer.animation(forKey: "position"))
        XCTAssertNotNil(layer.animation(forKey: "opacity"))
        XCTAssertEqual(layer.opacity, 0.25)
    }

    func testZeroDurationFadeClearsOnlyOpacityAndClampsTheTarget() throws {
        let (view, layer) = try page()
        LoomNavigationStage.move(view, to: 80, duration: 1, curve: .linear)
        LoomNavigationStage.fade(view, to: 0.25, duration: 1, curve: .linear)
        XCTAssertNotNil(layer.animation(forKey: "opacity"))

        LoomNavigationStage.fade(view, to: -1, duration: 0)

        XCTAssertEqual(layer.opacity, 0)
        XCTAssertNil(layer.animation(forKey: "opacity"))
        XCTAssertNotNil(layer.animation(forKey: "position"))
        XCTAssertEqual(view.frame.origin, NSPoint(x: 80, y: 12))
    }

    func testExplicitTimingInstallsNativeBasicAnimationsWithModelEndpoints() throws {
        let (view, layer) = try page()
        layer.opacity = 0.25
        let timing = CAMediaTimingFunction(controlPoints: 0.25, 0.5, 0.75, 1)
        var results: [Bool] = []
        LoomNavigationStage.move(view, to: 110, duration: 0.4, curve: .easeIn) { results.append($0) }
        LoomNavigationStage.fade(view, to: 2, duration: 0.3, curve: .linear, timing: timing)

        let move = try XCTUnwrap(layer.animation(forKey: "position") as? CABasicAnimation)
        XCTAssertFalse(move is CASpringAnimation)
        XCTAssertEqual(move.keyPath, "position")
        XCTAssertTrue(move.isAdditive)
        XCTAssertEqual(move.duration, 0.4)
        XCTAssertEqual(move.fillMode, .forwards)
        XCTAssertEqual((move.fromValue as? NSValue)?.pointValue, NSPoint(x: -80, y: 0))
        XCTAssertEqual((move.toValue as? NSValue)?.pointValue, .zero)
        XCTAssertEqual(view.frame.origin, NSPoint(x: 110, y: 12))
        XCTAssertTrue(results.isEmpty)
        move.delegate?.animationDidStop?(move, finished: false)
        XCTAssertEqual(results, [false])

        let fade = try XCTUnwrap(layer.animation(forKey: "opacity") as? CABasicAnimation)
        XCTAssertFalse(fade is CASpringAnimation)
        XCTAssertEqual(fade.keyPath, "opacity")
        XCTAssertFalse(fade.isAdditive)
        XCTAssertEqual(fade.duration, 0.3)
        XCTAssertEqual(fade.fillMode, .forwards)
        var point: [Float] = [0, 0]
        fade.timingFunction?.getControlPoint(at: 1, values: &point)
        XCTAssertEqual(point, [0.25, 0.5])
        XCTAssertEqual((fade.fromValue as? NSNumber)?.floatValue, 0.25)
        XCTAssertEqual((fade.toValue as? NSNumber)?.floatValue, 1)
        XCTAssertEqual(layer.opacity, 1)
    }

    func testDefaultMoveUsesAnAdditiveSpringAtTheRequestedSpeed() throws {
        let (view, layer) = try page()
        LoomNavigationStage.move(view, to: -50, duration: 0.2)

        let spring = try XCTUnwrap(layer.animation(forKey: "position") as? CASpringAnimation)
        XCTAssertEqual(spring.keyPath, "position")
        XCTAssertTrue(spring.isAdditive)
        XCTAssertEqual(spring.duration / Double(spring.speed), 0.2, accuracy: 0.0001)
        XCTAssertEqual((spring.fromValue as? NSValue)?.pointValue, NSPoint(x: 80, y: 0))
        XCTAssertEqual((spring.toValue as? NSValue)?.pointValue, .zero)
        XCTAssertEqual(view.frame.origin, NSPoint(x: -50, y: 12))
    }

    func testRepeatedAnimatedDestinationKeepsPendingMotion() throws {
        let (view, layer) = try page()
        LoomNavigationStage.move(view, to: 80, duration: 1, curve: .linear)
        LoomNavigationStage.fade(view, to: 0.25, duration: 1, curve: .linear)
        XCTAssertNil(layer.presentation())
        LoomNavigationStage.move(view, to: 80, duration: 0.2, curve: .easeOut)
        LoomNavigationStage.fade(view, to: 0.25, duration: 0.2, curve: .easeOut)
        XCTAssertEqual(layer.animation(forKey: "position")?.duration, 1)
        XCTAssertEqual(layer.animation(forKey: "opacity")?.duration, 1)
        LoomNavigationStage.move(view, to: 80, duration: 0)
        LoomNavigationStage.fade(view, to: 0.25, duration: 0)
        XCTAssertNil(layer.animation(forKey: "position"))
        XCTAssertNil(layer.animation(forKey: "opacity"))
    }
}
