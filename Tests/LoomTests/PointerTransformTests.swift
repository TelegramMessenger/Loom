import Foundation
@testable import LoomCore
import XCTest

final class PointerTransformTests: XCTestCase {
    private let tolerance = 1e-9

    func testSplitControlsAndSpecClamping() {
        let input: Value = .record([
            "pitch": .double(300),
            "yaw": .double(-250),
            "perspective": .double(.nan),
            "scale": .double(50),
            "returnSpring": .double(10),
            "origin": .list([.double(10), .double(-10)]),
            "shaderArgument": .double(2.5),
            "shaderFps": .double(60),
            "colorAxis": .double(1),
            "shiftOpacity": .double(-5),
            "roll": .double(9),
            "suspended": .bool(true),
            "frozen": .bool(false),
        ])
        let (clean, controls) = LoomPointerTransformControls.split(input)
        XCTAssertEqual(controls.roll, .pi, accuracy: tolerance)
        XCTAssertTrue(controls.suspended)
        XCTAssertFalse(controls.frozen)
        if case let .record(rec) = clean {
            XCTAssertNil(rec["roll"])
            XCTAssertNil(rec["suspended"])
            XCTAssertNil(rec["frozen"])
        } else {
            XCTFail("Expected record")
        }

        let spec = LoomPointerTransformSpec(value: clean)
        XCTAssertEqual(spec.pitch, .pi, accuracy: tolerance)
        XCTAssertEqual(spec.yaw, -.pi, accuracy: tolerance)
        XCTAssertEqual(spec.perspective, 0)
        XCTAssertEqual(spec.scale, 16)
        XCTAssertEqual(spec.spring, 4)
        XCTAssertEqual(spec.origin, CGPoint(x: 4, y: -4))
        XCTAssertNil(spec.shaderArgument)
        XCTAssertEqual(spec.shaderInterval, 1.0 / 60.0, accuracy: tolerance)
        XCTAssertEqual(spec.colorAxis, 1)
        XCTAssertEqual(spec.shiftOpacity, 0)
        XCTAssertTrue(spec.dependsOnSize)
        XCTAssertTrue(spec.hidesWithoutShift)
    }

    func testAimRollSpringAndShaderThrottle() {
        let spec = LoomPointerTransformSpec(value: .record([
            "pitch": .double(20),
            "yaw": .double(20),
            "perspective": .double(800),
            "returnSpring": .double(0.3),
            "shaderFps": .double(30),
        ]))
        var state = LoomPointerTransformState()
        state.aimNormalized(localPoint: CGPoint(x: 75, y: 25), frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        XCTAssertEqual(state.target.x, 0.5, accuracy: tolerance)
        XCTAssertEqual(state.target.y, -0.5, accuracy: tolerance)
        XCTAssertEqual(state.target.z, 1, accuracy: tolerance)
        XCTAssertTrue(state.moving)

        XCTAssertTrue(state.setRoll(2.5))
        _ = state.apply(LoomPointerTransformControls(roll: 2.0, suspended: false, frozen: false))
        XCTAssertEqual(state.roll, .pi, accuracy: tolerance)

        for _ in 0 ..< 60 { state.step(spec: spec, dt: 1.0 / 60.0) }
        XCTAssertEqual(state.pose.x, 0.5, accuracy: 0.01)
        XCTAssertEqual(state.pose.z, 1, accuracy: 0.05)

        state.aimNormalized(localPoint: CGPoint(x: -5, y: 10), frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        XCTAssertEqual(state.target, .zero)
        for _ in 0 ..< 240 { state.step(spec: spec, dt: 1.0 / 60.0) }
        XCTAssertEqual(state.pose, .zero)
        XCTAssertFalse(state.moving)

        state.target = SIMD3(1, 0, 1)
        state.shaderElapsed = 0.01
        XCTAssertFalse(state.shaderDue(spec: spec, throttled: true))
        state.shaderElapsed = 0.04
        XCTAssertTrue(state.shaderDue(spec: spec, throttled: true))
        XCTAssertTrue(state.shaderDue(spec: spec, throttled: false))
    }

    func testComposeTransformColorIndexAndShiftVisibility() {
        let spec = LoomPointerTransformSpec(value: .record([
            "pitch": .double(15),
            "yaw": .double(15),
            "perspective": .double(600),
            "scale": .double(1.1),
            "thickness": .double(8),
            "fit": .bool(true),
            "shift": .bool(true),
            "shiftOpacity": .double(0.5),
        ]))
        var state = LoomPointerTransformState()
        let idle = state.compose(spec: spec, size: CGSize(width: 200, height: 100), backingScale: 2)
        XCTAssertNil(idle.transform)
        XCTAssertFalse(idle.shiftVisible)

        state.pose = SIMD3(1, 0, 1)
        let active = state.compose(spec: spec, size: CGSize(width: 200, height: 100), backingScale: 2)
        XCTAssertNotNil(active.transform)
        XCTAssertTrue(active.shiftVisible)
        XCTAssertEqual(state.colorIndex(spec: spec, count: 5), 4)
        XCTAssertNil(state.colorIndex(spec: spec, count: 0))

        state.pose = SIMD3(-1, 0, 1)
        XCTAssertEqual(state.colorIndex(spec: spec, count: 5), 0)
    }
}
