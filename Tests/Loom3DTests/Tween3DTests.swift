import XCTest
import AppKit
import simd
@testable import Loom3D
@testable import LoomUI
import LoomCompiler
import LoomCore

final class Tween3DTests: XCTestCase {
    override func setUp() {
        Loom3D.install()
        DemoRig3D.register(named: "rig.glb")
    }

    func view(_ source: String) throws -> (LoomView, LoomScenePlugin) {
        let doc = try LoomCompiler.compile(source)
        let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 200), trust: .app)
        v.startSources()
        v.updateNow()
        return (v, try XCTUnwrap(v.plugin(LoomScenePlugin.self)))
    }

    func x(_ p: LoomScenePlugin, _ id: String = "a") -> Float { p.scene.node(id)?.worldPosition.x ?? .nan }

    func testDefaultCurveIsUnchanged() throws {
        let (v, p) = try view("""
        state x = 0
        Scene3D(camera: .ortho(size: 8)) { Mesh(.box).position([x, 0, 0]).animation(0.5).id("a") }.frame(height: 200)
        """)
        v.runtime.set("x", .int(4))
        v.updateNow()
        for _ in 0 ..< 16 { p.tick(1 / 128) }
        XCTAssertEqual(x(p), 4 * Scene3DModel.ease(0.25), accuracy: 1e-4, "the default tween keeps the cubic ease in and out")
        for _ in 0 ..< 16 { p.tick(1 / 128) }
        XCTAssertEqual(x(p), 2, accuracy: 1e-4)
        for _ in 0 ..< 40 { p.tick(1 / 128) }
        XCTAssertEqual(x(p), 4, accuracy: 1e-5)
    }

    func testCurvesFollowTheAnimationModifier() throws {
        func position(_ animation: String, after seconds: Double) throws -> Float {
            let (v, p) = try view("""
            state x = 0
            Scene3D(camera: .ortho(size: 8)) { Mesh(.box).position([x, 0, 0]).animation(\(animation)).id("a") }.frame(height: 200)
            """)
            v.runtime.set("x", .int(4))
            v.updateNow()
            for _ in 0 ..< Int(seconds * 128) { p.tick(1 / 128) }
            return x(p)
        }
        XCTAssertEqual(try position("duration: 1, curve: \"linear\"", after: 0.25), 1, accuracy: 1e-3)
        XCTAssertEqual(try position("duration: 1, curve: \"easeIn\"", after: 0.5), 4 * Float(LoomCurve.bezier(0.42, 0, 1, 1, 0.5)), accuracy: 1e-3)
        XCTAssertEqual(try position("duration: 1, curve: \"linear\", delay: 0.5", after: 0.75), 1, accuracy: 1e-3, "a delay holds the start")
        var peak: Float = 0
        let (v, p) = try view("""
        state x = 0
        Scene3D(camera: .ortho(size: 8)) { Mesh(.box).position([x, 0, 0]).animation(spring: 0.4, bounce: 0.4).id("a") }.frame(height: 200)
        """)
        v.runtime.set("x", .int(4))
        v.updateNow()
        for _ in 0 ..< 512 {
            p.tick(1 / 128)
            peak = max(peak, x(p))
        }
        XCTAssertGreaterThan(peak, 4.1, "a bouncy spring overshoots like in 2D")
        XCTAssertEqual(x(p), 4, accuracy: 1e-4, "and settles on the target")
    }

    static let legs = """
    state leg = 0
    state legStart = 0.0
    state clock = 0.0
    state late = 0.0
    on tick(dt) {
        clock += dt
        if clock - legStart >= 0.5 + late {
            legStart += 0.5
            leg += 1
        }
    }
    """

    func testLinearLegsKeepAConstantSpeedAcrossBoundaries() throws {
        for late in [0.0, 0.0625, 0.125] {
            let (v, p) = try view("""
            \(Self.legs)
            Scene3D(camera: .ortho(size: 8)) { Mesh(.box).position([leg, 0, 0]).animation(duration: 0.5, curve: "linear").id("a") }.frame(height: 200)
            """)
            v.runtime.set("late", .double(late))
            v.updateNow()
            var last = x(p)
            var steps: [Float] = []
            for frame in 0 ..< 96 {
                p.tick(1 / 16)
                let now = x(p)
                if frame > 12 { steps.append(now - last) }
                last = now
            }
            XCTAssertGreaterThan(steps.count, 60)
            for (i, step) in steps.enumerated() {
                XCTAssertEqual(step, 0.125, accuracy: 1e-4, "frame \(i): legs arriving \(late) s after the previous ends keep 2 m/s")
            }
        }
    }

    func testRetargetMidTweenStartsFromTheShownPosition() throws {
        for curve in ["duration: 1, curve: \"linear\"", "1"] {
            let (v, p) = try view("""
            state x = 0
            Scene3D(camera: .ortho(size: 8)) { Mesh(.box).position([x, 0, 0]).animation(\(curve)).id("a") }.frame(height: 200)
            """)
            v.runtime.set("x", .int(4))
            v.updateNow()
            for _ in 0 ..< 64 { p.tick(1 / 128) }
            let before = x(p)
            v.runtime.set("x", .int(-4))
            v.updateNow()
            XCTAssertEqual(x(p), before, accuracy: 1e-5, "\(curve): a new target doesn't jump")
            p.tick(1 / 128)
            XCTAssertLessThan(abs(x(p) - before), 0.08, "\(curve): it turns around from where it was")
            XCTAssertLessThanOrEqual(x(p), before)
            for _ in 0 ..< 200 { p.tick(1 / 128) }
            XCTAssertEqual(x(p), -4, accuracy: 1e-4)
        }
    }

    func testLocomotionMeasuresTheShownTweenSpeed() throws {
        let (_, p) = try view("""
        \(Self.legs)
        Scene3D(camera: .ortho(size: 8)) {
            Model("rig.glb").position([leg, 0, 0]).rotation([0, 90, 0]).animation(duration: 0.5, curve: "linear").play("idle").locomotion(walk: "walk", idle: "idle", speeds: [1.2, 2.8]).id("hero")
        }.frame(height: 200)
        """)
        var speeds: [Float] = []
        for frame in 0 ..< 160 {
            p.tick(1 / 16)
            if frame > 64, let speed = p.scene.node("hero")?.rig?.speed { speeds.append(speed) }
        }
        XCTAssertGreaterThan(speeds.count, 80)
        for speed in speeds { XCTAssertEqual(speed, 2, accuracy: 2e-3, "a linear tween reads as an exact 2 m/s") }
        XCTAssertEqual(p.scene.node("hero")?.animPlayer?.clipName, "walk")
    }
}
