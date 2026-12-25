import Foundation
import LoomCompiler
@testable import LoomCore
import LoomGeometry
import XCTest

final class PressFeedbackMotionTests: XCTestCase {
    private func root(_ source: String) throws -> Element {
        try LoomRuntime(document: LoomCompiler.compile(source)).root
    }

    func testPressScaleMotionAndActiveGuard() throws {
        let change = try XCTUnwrap(LoomPressScale(0.95, pressed: true, isDown: false))
        XCTAssertTrue(change.isMoving(after: 0))
        XCTAssertTrue(change.isMoving(after: LoomPressFeedback.springDuration - 0.01))
        XCTAssertFalse(change.isMoving(after: LoomPressFeedback.springDuration))
        XCTAssertEqual(change.value(after: 0), 1.0, accuracy: 1e-6)
        XCTAssertEqual(change.value(after: LoomPressFeedback.springDuration), 0.95, accuracy: 1e-6)
        XCTAssertEqual(LoomPressFeedback.remaining(after: LoomPressFeedback.springDuration), 0)

        let still = try XCTUnwrap(LoomPressScale(0.95, pressed: true, isDown: false, still: true))
        XCTAssertFalse(still.isMoving(after: 0))
        XCTAssertEqual(still.value(after: 0), 0.95, accuracy: 1e-6)

        let button = try root(#"Button("Go") { }.pressScale(0.95)"#)
        XCTAssertTrue(LoomPressFeedback.scalesActive(button))
        let disabled = try root(#"Button("Go") { }.pressScale(0.95).disabled(true)"#)
        XCTAssertFalse(LoomPressFeedback.scalesActive(disabled))
        let toggle = try root("state on = false\nToggle($on).pressScale(0.95)")
        XCTAssertFalse(LoomPressFeedback.scalesActive(toggle))
    }

    func testPressFadeInterpolationAndInstantMode() {
        let pressDown = LoomPressFade(from: 1, to: 0.6, start: 10)
        XCTAssertEqual(pressDown.duration, LoomPressFeedback.fadeDuration(pressed: true), accuracy: 1e-9)
        XCTAssertTrue(pressDown.isRunning(at: 10.02))
        XCTAssertFalse(pressDown.isRunning(at: 10.02, instant: true))
        XCTAssertEqual(pressDown.opacity(at: 10.02, instant: true), 0.6, accuracy: 1e-9)
        let mid = pressDown.opacity(at: 10.025)
        XCTAssertGreaterThan(mid, 0.6)
        XCTAssertLessThan(mid, 1.0)
        XCTAssertEqual(pressDown.opacity(at: 10 + pressDown.duration), 0.6, accuracy: 1e-9)

        let releaseUp = LoomPressFade(from: 0.6, to: 1, start: 20)
        XCTAssertEqual(releaseUp.duration, LoomPressFeedback.fadeDuration(pressed: false), accuracy: 1e-9)
        XCTAssertFalse(releaseUp.isRunning(at: 20 + releaseUp.duration + 0.001))
        XCTAssertEqual(releaseUp.opacity(at: 20 + releaseUp.duration + 0.001), 1.0, accuracy: 1e-9)
    }

    func testRippleWaveAndEligibility() throws {
        var wave = LoomRippleWave(reach: 100, start: 1.0)
        XCTAssertTrue(wave.isMoving(at: 1.0))
        XCTAssertEqual(wave.radius(at: 1.0), 0, accuracy: 1e-6)
        XCTAssertEqual(wave.radius(at: 1.0 + LoomRippleGeometry.growDuration), 100, accuracy: 1e-6)
        XCTAssertFalse(wave.isMoving(at: 1.0 + LoomRippleGeometry.growDuration + 0.001))
        XCTAssertEqual(wave.opacity(at: 1.0 + LoomRippleGeometry.growDuration), 1.0, accuracy: 1e-6)

        wave.end = 2.0
        XCTAssertTrue(wave.isMoving(at: 2.0))
        XCTAssertEqual(wave.opacity(at: 2.0), 1.0, accuracy: 1e-6)
        XCTAssertEqual(wave.opacity(at: 2.0 + LoomRippleGeometry.fadeDuration / 2), 0.5, accuracy: 1e-6)
        XCTAssertEqual(wave.opacity(at: 2.0 + LoomRippleGeometry.fadeDuration), 0.0, accuracy: 1e-6)

        let explicit = try root(#"Button("Go") { }.ripple(.accent)"#)
        XCTAssertNotNil(LoomPressFeedback.rippleColor(of: explicit))
        let fallback = try root(#"Button("Go") { }"#)
        XCTAssertNil(LoomPressFeedback.rippleColor(of: fallback, defaultFeedback: false))
        XCTAssertEqual(LoomPressFeedback.rippleColor(of: fallback, defaultFeedback: true), .token("track"))
        let disabled = try root(#"Button("Go") { }.ripple(.accent).disabled(true)"#)
        XCTAssertNil(LoomPressFeedback.rippleColor(of: disabled, defaultFeedback: true))
        let toggle = try root("state on = false\nToggle($on).ripple(.accent)")
        XCTAssertNil(LoomPressFeedback.rippleColor(of: toggle, defaultFeedback: true))
    }
}
