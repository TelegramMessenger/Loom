import AppKit
import Metal
import XCTest
@testable import Loom3D
import LoomCompiler
import LoomCore
import LoomUI

final class ClockWrapTests: XCTestCase {
    override func setUp() {
        super.setUp()
        Loom3D.install()
    }

    final class Stage {
        let view: LoomView
        let plugin: LoomScenePlugin
        let target: MTLTexture

        init?(_ source: String) throws {
            view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 240, height: 160), trust: .app)
            view.startSources()
            view.updateNow()
            guard let plugin = view.plugin(LoomScenePlugin.self), let renderer = plugin.renderer else { return nil }
            _ = renderer.metal.glyphResources(wait: true)
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 480, height: 320, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .shared
            guard let target = renderer.metal.device.makeTexture(descriptor: d) else { return nil }
            self.plugin = plugin
            self.target = target
        }

        func frame(at time: Double) -> [UInt8] {
            plugin.scene.time = time
            plugin.render(dt: 0, snapshot: target)
            plugin.renderer?.waitIdle()
            var pixels = [UInt8](repeating: 0, count: 480 * 320 * 4)
            target.getBytes(&pixels, bytesPerRow: 480 * 4, from: MTLRegionMake2D(0, 0, 480, 320), mipmapLevel: 0)
            return pixels
        }
    }

    static func changed(_ a: [UInt8], _ b: [UInt8]) -> Double {
        var n = 0
        for i in 0..<(a.count / 4) where abs(Int(a[i * 4]) + Int(a[i * 4 + 1]) + Int(a[i * 4 + 2]) - Int(b[i * 4]) - Int(b[i * 4 + 1]) - Int(b[i * 4 + 2])) > 60 { n += 1 }
        return Double(n) / Double(a.count / 4)
    }

    func steps(_ stage: Stage, around center: Double, step: Double) -> [Double] {
        var frames: [[UInt8]] = []
        for k in -3...3 { frames.append(stage.frame(at: center + Double(k) * step + step / 2)) }
        return (1..<frames.count).map { Self.changed(frames[$0 - 1], frames[$0]) }
    }

    func testLiveGlyphsWaterAndParticlesCrossTheClockWrapSmoothly() throws {
        let wrap = LoomScenePlugin.clockWrap
        guard let surfaces = try Stage("""
            Scene3D(camera: .perspective(fov: 40, position: [0, 6, 5], target: [0, 0, 0]), background: "#000000", shadows: false, gust: 1.4) {
                Light(.ambient, intensity: 0.8)
                Light(.directional, intensity: 0.8, direction: [0, -1, -0.4])
                Mesh(.plane).size([4, 1, 6]).position([-2.2, 0, 0]).material(.glyphs("#ffffff", alphabet: "#o+:=", scale: 3, ink: 3, live: ["rate": 0.5, "wind": 1, "motion": 0]))
                Mesh(.plane).size([4, 1, 6]).position([2.2, 0, 0]).material(.water("#3060a0", live: ["rate": 0.3]))
            }.frame(width: 240, height: 160)
            """) else { throw XCTSkip("Metal unavailable") }
        for center in [wrap * 0.5, wrap, wrap * 3] {
            let s = steps(surfaces, around: center, step: 0.02)
            let calm = s.enumerated().filter { $0.offset != 2 }.map(\.element).max() ?? 0
            XCTAssertLessThan(s[2], max(calm * 2.5, 0.02), "glyphs and water at t = \(center): steps \(s)")
        }
        guard let particles = try Stage("""
            Scene3D(camera: .perspective(fov: 40, position: [0, 3, 8], target: [0, 1, 0]), background: "#000000", shadows: false) {
                Particles3D(count: 300, at: [0, 1.5, 0], area: [6, 2, 4], velocity: [[-0.2, -0.1, 0], [0.2, 0.1, 0]], life: 7.3, glyphs: "*", color: "#ffffff", size: [0.2, 0.2], lit: false, seed: 5)
            }.frame(width: 240, height: 160)
            """) else { throw XCTSkip("Metal unavailable") }
        for center in [wrap * 0.5, wrap, wrap * 2] {
            let s = steps(particles, around: center, step: 0.02)
            let calm = s.enumerated().filter { $0.offset != 2 }.map(\.element).max() ?? 0
            XCTAssertLessThan(s[2], max(calm * 2.5, 0.01), "particles at t = \(center): steps \(s)")
        }
    }

    func testAGustChangeEasesInsteadOfRerollingEveryGlyph() throws {
        guard let stage = try Stage("""
            state gust = 1
            Scene3D(camera: .perspective(fov: 40, position: [0, 6, 5], target: [0, 0, 0]), background: "#000000", shadows: false, gust: gust) {
                Light(.ambient, intensity: 1)
                Mesh(.plane).size([8, 1, 6]).material(.glyphs("#ffffff", alphabet: "#o+:=", scale: 3, ink: 3, live: ["rate": 0, "wind": 1, "motion": 0]))
            }.frame(width: 240, height: 160)
            """) else { throw XCTSkip("Metal unavailable") }
        let before = stage.frame(at: 1000)
        let mid = stage.frame(at: 1000.02)
        let calm = Self.changed(before, mid)
        stage.view.runtime.set("gust", .double(2.5))
        stage.view.updateNow()
        let after = stage.frame(at: 1000.04)
        let jump = Self.changed(mid, after)
        XCTAssertLessThan(jump, max(calm * 3, 0.03), "a stronger gust speeds glyphs up gradually (calm \(calm), after the change \(jump))")
        XCTAssertGreaterThan(stage.plugin.phases.gust, 1.0)
        XCTAssertLessThan(stage.plugin.phases.gust, 1.2, "eased over about two seconds")
        _ = stage.frame(at: 1004)
        XCTAssertEqual(stage.plugin.phases.gust, 2.5, accuracy: 0.01)
    }
}
