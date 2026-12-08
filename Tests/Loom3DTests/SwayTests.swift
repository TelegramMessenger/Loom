import AppKit
import simd
import XCTest
@testable import Loom3D
import LoomCompiler
import LoomCore
import LoomUI

final class SwayTests: XCTestCase {
    override func setUp() {
        super.setUp()
        Loom3D.install()
    }

    func scene(_ nodes: String, states: String = "") throws -> (LoomView, LoomScenePlugin) {
        let doc = try LoomCompiler.compile("""
        \(states)
        Scene3D(camera: .perspective(fov: 50, position: [0, 6, 10], target: [0, 0, 0]), background: "#000", shadows: false) {
        \(nodes)
        }.frame(width: 300, height: 200)
        """)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 200), trust: .app)
        view.startSources()
        view.updateNow()
        return (view, try XCTUnwrap(view.plugin(LoomScenePlugin.self)))
    }

    func testCompilerChecksSway() {
        XCTAssertNoThrow(try LoomCompiler.compile("Scene3D(background: \"#000\") { Mesh(.box).sway(wind: true, push: [\"hero\"], radius: 1.5, stiffness: 8, damping: 0.5, amount: 2, kick: 1) }.frame(height: 100)"))
        XCTAssertThrowsError(try LoomCompiler.compile("Scene3D(background: \"#000\") { Mesh(.box).sway(stiffness: 100) }.frame(height: 100)"))
        XCTAssertThrowsError(try LoomCompiler.compile("Scene3D(background: \"#000\") { Mesh(.box).sway(gust: 1) }.frame(height: 100)"))
        XCTAssertNoThrow(try LoomCompiler.compile("Scene3D(background: \"#000\") { GlyphGrass(area: [4, 4], push: [\"hero\"], pushRadius: 1.4) }.frame(height: 100)"))
    }

    func testWindRipplesAFieldAsAWave() throws {
        let (_, p) = try scene("""
            for i in range(6) key i { Mesh(.box).size([0.2, 1, 0.2]).position([i * 1.0 - 3, 0.5, 0]).sway().id("stalk\\(i)") }
        """)
        for _ in 0..<90 { p.tick(1 / 60) }
        let tilts = (0..<6).compactMap { p.scene.node("stalk\($0)")?.sway.tilt }
        XCTAssertEqual(tilts.count, 6)
        XCTAssertTrue(tilts.allSatisfy { simd_length($0) > 0.01 && $0.x > 0 }, "the default breeze leans every stalk downwind")
        XCTAssertGreaterThan(Set(tilts.map { Int($0.x * 1000) }).count, 3, "the phase follows position, so the field ripples")
        XCTAssertTrue(p.scene.swaying)
        XCTAssertTrue(p.wantsClock)
        let stalk = try XCTUnwrap(p.scene.node("stalk0"))
        let top = stalk.world * F4(0, 1, 0, 0)
        XCTAssertGreaterThan(top.x, 0.005, "the tilt reaches the drawn transform")
    }

    func testMoversPushPlantsAwayAndTheySpringBack() throws {
        let (view, p) = try scene("""
            Mesh(.box).size([0.2, 1, 0.2]).position([0, 0.5, 0]).sway(wind: false, push: ["hero"], radius: 1.5, stiffness: 6, damping: 0.4).id("plant")
            Mesh(.box).size(0.4).position([x, 0.2, 0]).id("hero")
        """, states: "state x = -0.6")
        for _ in 0..<40 { p.tick(1 / 60) }
        let plant = try XCTUnwrap(p.scene.node("plant"))
        XCTAssertGreaterThan(plant.sway.tilt.x, 0.05, "the plant leans right, away from the hero on its left")
        view.runtime.set("x", .double(-6))
        view.updateNow()
        var crossed = false
        for _ in 0..<240 {
            p.tick(1 / 60)
            if plant.sway.tilt.x < -0.002 { crossed = true }
        }
        XCTAssertTrue(crossed, "it springs back past upright before settling")
        XCTAssertLessThan(simd_length(plant.sway.tilt), 0.002)
        XCTAssertFalse(p.scene.swaying, "a settled plant with no wind stops the clock")
    }

    func testKickShakesDeterministically() throws {
        func run() throws -> SIMD2<Float> {
            let (view, p) = try scene("Mesh(.box).size([0.2, 1, 0.2]).position([0, 0.5, 0]).sway(wind: false, kick: k).id(\"plant\")", states: "state k = 0")
            for _ in 0..<10 { p.tick(1 / 60) }
            let plant = try XCTUnwrap(p.scene.node("plant"))
            XCTAssertEqual(plant.sway.tilt, .zero, "the first value is no kick")
            view.runtime.set("k", .int(1))
            view.updateNow()
            for _ in 0..<6 { p.tick(1 / 60) }
            return plant.sway.tilt
        }
        let a = try run(), b = try run()
        XCTAssertGreaterThan(simd_length(a), 0.02, "changing kick shakes the node")
        XCTAssertEqual(a, b, "the same id and kick count shake the same way")
    }

    func testOffscreenWindNodesWaitAndGrassPushersReachTheShader() throws {
        let (_, p) = try scene("""
            Mesh(.box).size([0.2, 1, 0.2]).position([0, 0.5, -400]).sway().id("far")
            Mesh(.box).size(0.4).position([1, 0.2, 0]).id("hero")
            GlyphGrass(area: [6, 6], density: 4, push: ["hero"], pushRadius: 1.3)
        """)
        for _ in 0..<30 { p.tick(1 / 60) }
        XCTAssertEqual(try XCTUnwrap(p.scene.node("far")).sway.tilt, .zero, "nodes outside the view aren't simulated")
        XCTAssertEqual(p.uniforms.pushers[0], 1, accuracy: 1e-4)
        XCTAssertEqual(p.uniforms.pushers[3], 1.3, accuracy: 1e-4)
    }
}
