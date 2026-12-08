import AppKit
import Metal
import XCTest
@testable import Loom3D
import LoomCompiler
import LoomCore
import LoomUI

final class AmbientCadenceTests: XCTestCase {
    override func setUp() {
        super.setUp()
        Loom3D.install()
    }

    func testAmbientOnlyScenesRunAt60HzUntilTheUserActs() throws {
        let doc = try LoomCompiler.compile("""
        state z = 8
        Scene3D(camera: .perspective(fov: 40, position: [0, 4, z], target: [0, 0, 0]), background: "#000") {
            Light(.directional, intensity: 1, direction: [0, -1, -0.5])
            Mesh(.box).material(.glyphs("#ffffff", live: ["rate": 0.5])).sway(amount: 0.2)
            Mesh(.plane).size([8, 1, 8]).material(.water("#246"))
        }.frame(width: 200, height: 150)
        """)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 200, height: 150), trust: .app)
        view.startSources()
        view.updateNow()
        let plugin = try XCTUnwrap(view.plugin(LoomScenePlugin.self))
        plugin.scene.update(dt: 0.016)
        if let renderer = plugin.renderer {
            _ = renderer.metal.glyphResources(wait: true)
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 400, height: 300, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]
            if let target = renderer.metal.device.makeTexture(descriptor: d) { plugin.render(dt: 0, snapshot: target) }
            XCTAssertFalse(renderer.glyphsPending)
        }
        XCTAssertTrue(plugin.wantsClock, "sway, shimmer and water keep the scene alive")
        plugin.lastInteraction = 0
        XCTAssertFalse(plugin.wantsFullRate, "nothing but ambient motion: the scene runs at \(LoomScenePlugin.ambientFps) Hz")
        plugin.noteInteraction()
        XCTAssertTrue(plugin.wantsFullRate, "pointer or key input brings back the full rate")
        plugin.lastInteraction = CACurrentMediaTime() - LoomScenePlugin.ambientAfter - 0.1
        XCTAssertFalse(plugin.wantsFullRate)
        view.runtime.set("z", .double(6))
        view.updateNow()
        XCTAssertTrue(plugin.wantsFullRate, "a camera the document moves renders at the full rate")
    }
}
