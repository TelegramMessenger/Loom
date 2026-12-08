import AppKit
import Metal
import XCTest
@testable import Loom3D
import LoomCompiler
import LoomCore
import LoomModelPayload
import LoomUI

final class MemoryReleaseTests: XCTestCase {
    override func setUp() {
        super.setUp()
        Loom3D.install()
    }

    func testModelCopiesLeaveTheCPUAfterUploadAndPartBoundsStay() throws {
        guard let metal = Metal3D.shared() else { throw XCTSkip("Metal unavailable") }
        let reference = try Model3DAsset(id: "parts", payload: ModelPartTests.payload())
        let uploaded = try Model3DAsset(id: "parts", payload: ModelPartTests.payload())
        for sub in uploaded.submeshes { XCTAssertNotNil(metal.gpu(sub)) }
        XCTAssertTrue(uploaded.submeshes.allSatisfy { $0.vertices.isEmpty && $0.indices.isEmpty }, "vertex and index arrays live only on the GPU once uploaded")
        XCTAssertTrue(uploaded.submeshes.allSatisfy { $0.gpu?.indexCount ?? 0 > 0 })
        for name in ["entry.a", "entry.b", "entry.c", "root"] {
            let a = try XCTUnwrap(reference.part(named: name)), b = try XCTUnwrap(uploaded.part(named: name))
            XCTAssertEqual(a.lo, b.lo, name)
            XCTAssertEqual(a.hi, b.hi, name)
            XCTAssertEqual(a.triangles, b.triangles, name)
        }
    }

    func testHiddenScenesGiveBackDrawablesAndTheShadowMap() throws {
        guard let frame = try Ascii3DTests.render("""
            Scene3D(camera: .perspective(fov: 40, position: [0, 3, 6], target: [0, 0, 0]), background: "#000") {
                Light(.directional, intensity: 1, direction: [0, -1, -0.5])
                Mesh(.box).castShadow(true)
                Mesh(.plane).size([6, 1, 6])
            }.frame(width: 200, height: 150)
            """, size: CGSize(width: 200, height: 150)), let renderer = frame.plugin.renderer else { throw XCTSkip("Metal unavailable") }
        XCTAssertNotNil(renderer.shadowMap)
        renderer.releaseOffscreenMemory()
        XCTAssertNil(renderer.shadowMap)
        XCTAssertEqual(renderer.layer.drawableSize, CGSize(width: 1, height: 1))
        XCTAssertTrue(renderer.releasedOffscreen)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 400, height: 300, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        let target = try XCTUnwrap(renderer.metal.device.makeTexture(descriptor: d))
        frame.plugin.render(dt: 0, snapshot: target)
        XCTAssertFalse(renderer.releasedOffscreen, "the next frame brings everything back")
        XCTAssertNotNil(renderer.shadowMap)
        XCTAssertGreaterThan(renderer.layer.drawableSize.width, 1)
    }

    func testTheModelCacheEmptiesAfterTheLastSceneCloses() throws {
        guard Metal3D.shared() != nil else { throw XCTSkip("Metal unavailable") }
        ModelLibrary.register(name: "trim.glb", payload: ModelPartTests.payload())
        LoomScenePlugin.trimModelsAfter = 0.05
        defer { LoomScenePlugin.trimModelsAfter = 10 }
        let before = LoomScenePlugin.liveScenes
        autoreleasepool {
            let doc = try? LoomCompiler.compile("Scene3D(background: \"#000\") { Model(\"trim.glb\") }.frame(width: 200, height: 150)")
            guard let doc else { return }
            let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 200, height: 150), trust: .app)
            view.startSources()
            view.updateNow()
            XCTAssertEqual(LoomScenePlugin.liveScenes, before + 1)
            XCTAssertNotNil(ModelLibrary.asset(named: "trim.glb", trust: .app))
            XCTAssertGreaterThan(ModelLibrary.cachedAssetCount, 0)
        }
        XCTAssertEqual(LoomScenePlugin.liveScenes, before, "a closed scene stops counting")
        guard before == 0 else { return }
        let deadline = Date().addingTimeInterval(2)
        while ModelLibrary.cachedAssetCount > 0, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertEqual(ModelLibrary.cachedAssetCount, 0, "models leave memory once no scene shows them")
        XCTAssertNotNil(ModelLibrary.asset(named: "trim.glb", trust: .app), "and come back from the payload on the next open")
    }
}
