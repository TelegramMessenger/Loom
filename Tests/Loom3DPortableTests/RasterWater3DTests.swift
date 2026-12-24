@testable import Loom3D
import LoomCore
import LoomSIMD
import XCTest

final class RasterWater3DTests: XCTestCase {
    func testRipplesFollowTheSourceAndDisappearWhenItHides() throws {
        let stage = try SceneStage(nodes: """
        Mesh(.plane).material(.water("#06121c", ripples: ["buoy", "absent"]))
        Mesh(.box).position([x, 0, 0]).visible(show).id("buoy")
        """, states: "state x = 0.0\nstate show = true")
        var water = RasterWater3D()
        let first = SIMD2<Float>(.pi / 40, 0), second = first + SIMD2(1, 0)
        stage.step(0)
        water.update(stage.scene)
        let crest = water.waves(first, 0, 0)
        XCTAssertGreaterThan(crest, 0.8)
        try stage.set("x", .double(1))
        stage.step(0)
        water.update(stage.scene)
        XCTAssertLessThan(water.waves(first, 0, 0), 0.1)
        XCTAssertEqual(water.waves(second, 0, 0), crest, accuracy: 0.001)
        try stage.set("show", .bool(false))
        stage.step(0)
        water.update(stage.scene)
        XCTAssertEqual(water.waves(second, 0, 0), 0)
    }

    func testRainIsDeterministicAndUsesOnlyShownSources() throws {
        let stage = try SceneStage(nodes: """
        Mesh(.plane).material(.water("#06121c"))
        Particles3D(count: 12, rings: 1).visible(rain)
        Particles3D(count: 6, rings: 0)
        """, states: "state rain = true")
        var water = RasterWater3D()
        func scan() -> [Float] {
            stage.step(0)
            water.update(stage.scene)
            return (0..<512).map { i in water.waves(SIMD2(Float(i % 32), Float(i / 32)) * 0.07, 0, 0) }
        }
        let wet = scan()
        XCTAssertTrue(wet.contains { $0 > 0.1 })
        XCTAssertEqual(scan(), wet)
        stage.scene.time = 0.25
        XCTAssertNotEqual(scan(), wet)
        try stage.set("rain", .bool(false))
        XCTAssertTrue(scan().allSatisfy { $0 == 0 })
    }

    func testTheGridKeepsDriftingWhenTheWaveClockWraps() throws {
        let stage = try SceneStage(nodes: "Mesh(.plane).material(.water(\"#06121c\"))")
        stage.step(0)
        let scene = stage.scene
        var water = RasterWater3D()
        scene.time = 4095.9999
        water.update(scene)
        let p = SIMD2<Float>(-0.6, 1.4)
        let waves = water.waves(p, 0, 1), drift = water.drift
        scene.time = 4096.0001
        water.update(scene)
        XCTAssertEqual(water.drift.x, drift.x, accuracy: 0.0001)
        XCTAssertGreaterThan(water.drift.x, 490)
        XCTAssertEqual(water.waves(p, 0, 1), waves, accuracy: 0.01)
    }

    func testShadowAttenuatesOnlyTheSunAndGlintsUseAllFourPointLights() {
        var light = RasterLight3D()
        light.eye = F4(0, 3, 4, 0)
        light.towardsSun = F4(0, 0.6, -0.8, 0)
        light.sun = F4(1, 0, 0, 0)
        let position = F4(0, 3, -4, 0)
        for _ in 0..<3 { light.points.append((position, 1, F4(0, 0, 1, 0))) }
        light.points.append((position, 4, F4(0, 1, 0, 0)))
        let day = RasterWater3D.reflection(.zero, 0, light, 1)
        let shade = RasterWater3D.reflection(.zero, 0, light, 0)
        XCTAssertGreaterThan(day.x, 0.95)
        XCTAssertEqual(shade.x, 0)
        XCTAssertEqual(shade.y, day.y)
        XCTAssertEqual(shade.y, 0.5, accuracy: 0.02)
        XCTAssertEqual(day.z, 0)
        XCTAssertEqual(RasterWater3D.reflection(position, 0, light, 0), .zero)
    }
}
