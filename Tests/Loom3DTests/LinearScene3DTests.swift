import AppKit
import XCTest
@testable import Loom3D
import LoomCompiler
import LoomCore
import LoomUI

final class LinearScene3DTests: XCTestCase {
    private static let side = 80

    override func setUp() {
        super.setUp()
        Loom3D.install()
    }

    private static func picture(_ draw: (CGContext) -> Void) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        draw(context)
        return try XCTUnwrap(context.makeImage())
    }

    private struct Shot {
        var bytes: [UInt8]
        var drawCalls: Int
        func at(_ x: Int, _ y: Int) -> [Int] {
            let i = (y * LinearScene3DTests.side + x) * 4
            return [Int(bytes[i + 2]), Int(bytes[i + 1]), Int(bytes[i]), Int(bytes[i + 3])]
        }
        var centre: [Int] { at(LinearScene3DTests.side / 2, LinearScene3DTests.side / 2) }
    }

    private func shot(_ nodes: String, linear: Bool = true, trust: LoomTrust = .app, scene: (Element) throws -> Void = { _ in }) throws -> Shot {
        let size = CGFloat(Self.side / 2)
        let half = try Self.picture { $0.setFillColor(red: 1, green: 0, blue: 0, alpha: 1); $0.fill(CGRect(x: 0, y: 0, width: 16, height: 32)); $0.setFillColor(red: 0, green: 0, blue: 1, alpha: 1); $0.fill(CGRect(x: 16, y: 0, width: 16, height: 32)) }
        let spark = try Self.picture { $0.setFillColor(red: 1, green: 1, blue: 1, alpha: 1); $0.fill(CGRect(x: 0, y: 0, width: 32, height: 32)) }
        var theme = LoomTheme.light
        theme.images = { $0 == "half" ? half : $0 == "spark" ? spark : nil }
        let document = try LoomCompiler.compile("Scene3D(camera: .perspective(fov: 45, position: [0, 0, 5], target: [0, 0, 0]), shadows: false, linear: \(linear)) { \(nodes) }.frame(width: \(Int(size)), height: \(Int(size)))")
        let view = LoomView(document: document, theme: theme, frame: NSRect(x: 0, y: 0, width: size, height: size), trust: trust)
        let window = SnapshotWindow(hosting: view)
        defer { window.close() }
        view.startSources()
        view.updateNow()
        let plugin = try XCTUnwrap(view.plugin(LoomScenePlugin.self))
        guard let renderer = plugin.renderer else { throw XCTSkip("no Metal device") }
        plugin.render(dt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: renderer.pixelFormat, width: Self.side, height: Self.side, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let texture = try XCTUnwrap(renderer.metal.device.makeTexture(descriptor: descriptor))
        let deadline = Date().addingTimeInterval(5)
        repeat {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            plugin.render(dt: 0, snapshot: texture)
        } while renderer.texturesPending && trust == .app && Date() < deadline
        XCTAssertEqual(renderer.pixelFormat, linear ? .bgra8Unorm_srgb : .bgra8Unorm)
        var bytes = [UInt8](repeating: 0, count: Self.side * Self.side * 4)
        texture.getBytes(&bytes, bytesPerRow: Self.side * 4, from: MTLRegionMake2D(0, 0, Self.side, Self.side), mipmapLevel: 0)
        try scene(view.runtime.root)
        return Shot(bytes: bytes, drawCalls: renderer.stats.drawCalls)
    }

    private func portable(_ root: Element) throws -> [UInt8] {
        var scene = root
        root.forEachDescendant { if $0.kind == .scene3D { scene = $0 } }
        let half = SceneSprite3D(width: 32, height: 32, bgra: (0..<32 * 32).flatMap { pixel -> [UInt8] in pixel % 32 < 16 ? [0, 0, 255, 255] : [255, 0, 0, 255] })
        let driver = SceneDriver3D(trust: .app)
        driver.sync(scene)
        XCTAssertTrue(driver.draw(width: Self.side, height: Self.side) { $0 == "half" ? half : nil })
        var bytes = driver.pixels
        for i in stride(from: 0, to: bytes.count, by: 4) { bytes.swapAt(i, i + 2) }
        return bytes
    }

    private func assertNear(_ a: [Int], _ b: [Int], _ tolerance: Int = 3, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(zip(a, b).allSatisfy { abs($0 - $1) <= tolerance }, "\(a) is not \(b)", file: file, line: line)
    }

    func testAmbientLightAndUnlitColoursAreExactInLinearLight() throws {
        assertNear(try shot("Light(.ambient, intensity: 1) Mesh(.box).size(1).material(.unlit(\"#336699\"))").centre, [0x33, 0x66, 0x99, 255], 1)
        assertNear(try shot("Light(.ambient, intensity: 0.5) Mesh(.box).size(1).material(.gloss(\"#ffffff\", roughness: 1))").centre, [188, 188, 188, 255], 1)
        XCTAssertEqual(try shot("Mesh(.box).size(1)").at(2, 2), [0, 0, 0, 0], "an empty part of the scene stays clear")
    }

    func testAPointLightFallsWithTheSquareOfTheDistance() throws {
        func level(_ distance: Int) throws -> Float {
            let value = try shot("Light(.point, intensity: 4, range: 1000).position([0, 0, \(distance)]) Mesh(.plane).size(3).rotation([90, 0, 0]).material(.gloss(\"#ffffff\", roughness: 1))").centre[0]
            return SceneLight3D.linear(Float(value) / 255)
        }
        XCTAssertEqual(try level(4) / level(8), 4, accuracy: 0.3)
    }

    func testPicturesSlideOverAGlossySurfaceAndGlow() throws {
        func surface(_ map: String) throws -> Shot { try shot("Light(.ambient, intensity: 1) Mesh(.plane).size(3).rotation([90, 0, 0]).material(.gloss(\"#ffffff\", roughness: 1, \(map)))") }
        let still = try surface("texture: [\"asset\": \"half\", \"wrap\": \"repeat\"]")
        assertNear(still.at(30, 40), [255, 0, 0, 255], 2)
        assertNear(still.at(50, 40), [0, 0, 255, 255], 2)
        let slid = try surface("texture: [\"asset\": \"half\", \"wrap\": \"repeat\", \"offset\": [0.5, 0]]")
        assertNear(slid.at(30, 40), [0, 0, 255, 255], 2)
        let glow = try shot("Light(.ambient, intensity: 0) Mesh(.plane).size(3).rotation([90, 0, 0]).material(.gloss(\"#000000\", emissive: \"half\", emission: 0.5, roughness: 1))")
        assertNear(glow.at(30, 40), [188, 0, 0, 255], 2)
    }

    func testTheRendererOfLoomDesktopDrawsTheSamePicture() throws {
        let lights = "Light(.ambient, intensity: 0.2) Light(.directional, intensity: 0.5, direction: [0.5, -0.6, -1]) Light(.point, intensity: 6, range: 20).position([3, 3, 4]) "
        for nodes in [
            "Mesh(.sphere).size(3).material(.gloss(\"#8a6cff\", metalness: 0.2, roughness: 0.3, clearcoat: 0.7, coatRoughness: 0.1, fill: 0.5))",
            "Mesh(.box).size(1.6).rotation([30, 40, 0]).color(\"#e5484d\")",
            "Mesh(.sphere).size(3).material(.gloss(\"#ffffff\", texture: [\"asset\": \"half\", \"wrap\": \"mirror\", \"offset\": [0.2, 0], \"scale\": 2], emissive: \"half\", emission: 0.3, roughness: 0.6))",
            "Mesh(.plane).size(3).rotation([70, 0, 0]).material(.gloss(\"#ffffff\", texture: \"half\"))",
        ] {
            var cpu: [UInt8] = []
            let gpu = try shot(lights + nodes) { cpu = try portable($0) }.bytes
            XCTAssertEqual(cpu.count, gpu.count)
            let differences = zip(cpu, gpu).map { abs(Int($0) - Int($1)) }
            let mean = Double(differences.reduce(0, +)) / Double(differences.count), far = differences.filter { $0 > 8 }.count
            print("CPU and Metal: mean difference \(mean), largest \(differences.max() ?? 0), more than 8 levels in \(far) of \(differences.count) channels: \(nodes)")
            XCTAssertLessThan(mean, 1, nodes)
            XCTAssertLessThan(far, differences.count / 50, nodes)
        }
    }

    func testEmittersBlendInBothKindsOfScene() throws {
        for linear in [true, false] {
            let plain = try shot("Emitter3D(image: \"spark\", rate: 1, life: 9, velocity: 0, size: 0.5, color: \"#ff8000\", warmUp: 1.5)", linear: linear)
            assertNear(plain.centre, [255, 128, 0, 255], 2)
            XCTAssertEqual(plain.at(4, 4)[3], 0)
        }
        let added = try shot("Emitter3D(image: \"spark\", rate: 2, life: 9, velocity: 0, size: 0.5, intensity: 0.25, blend: \"additive\", warmUp: 1.2)")
        assertNear(Array(added.centre.prefix(3)), [188, 188, 188], 2)
        let hidden = try shot("Light(.ambient, intensity: 1) Mesh(.box).size(1).position([0, 0, 2]).material(.unlit(\"#00ff00\")) Emitter3D(image: \"spark\", rate: 1, life: 9, velocity: 0, size: 0.2, warmUp: 1.5)")
        assertNear(hidden.centre, [0, 255, 0, 255], 1)
    }

    func testASheetBlendsOneCellIntoTheNext() throws {
        let halfway = try shot("Emitter3D(image: \"half\", frames: [2, 1], fps: 0.5, rate: 1, life: 9, velocity: 0, size: 0.5, warmUp: 1.99)").centre
        XCTAssertGreaterThan(halfway[0], 60)
        XCTAssertGreaterThan(halfway[2], 60)
    }

    func testSmallAndLargeEmittersDrawTheirOldestAndYoungestParticles() throws {
        for (rate, calls) in [(100, 3), (160, 4), (3000, 1)] {
            let drawn = try shot("Emitter3D(image: \"spark\", rate: \(rate), life: 9, velocity: 1, direction: [1, 0, 0], size: 0.1, warmUp: 1.5)")
            XCTAssertEqual(drawn.drawCalls, calls)
            assertNear(drawn.at(42, 40), [255, 255, 255, 255])
            assertNear(drawn.at(67, 40), [255, 255, 255, 255])
            XCTAssertEqual(drawn.at(74, 40)[3], 0)
        }
    }

    func testATickThatChangesNothingDoesNotUpdateTheDocument() throws {
        let document = try LoomCompiler.compile("""
        state left = 2
        on tick(dt) { if left > 0 { left -= 1 } }
        Scene3D(camera: .perspective(fov: 45, position: [0, 0, 5], target: [0, 0, 0])) { Mesh(.box).position([left, 0, 0]) }.frame(width: 40, height: 40)
        """)
        let view = LoomView(document: document, frame: NSRect(x: 0, y: 0, width: 40, height: 40), trust: .app)
        view.startSources()
        view.updateNow()
        let plugin = try XCTUnwrap(view.plugin(LoomScenePlugin.self))
        var updates = 0
        view.onUpdate = { _ in updates += 1 }
        for _ in 0..<5 { plugin.tick(1.0 / 60) }
        XCTAssertEqual(plugin.stats.ticks, 5)
        XCTAssertEqual(updates, 2)
        XCTAssertEqual(plugin.scene.nodes.first { $0.kind == .mesh }?.pos.x, 0)
    }

    func testAQuietSceneRunsNoTicksAndStillSlidesItsPictures() throws {
        let document = try LoomCompiler.compile("""
        state busy = true
        state elapsed = 0.0
        on tick(dt) { elapsed += dt }
        Scene3D(camera: .perspective(fov: 45, position: [0, 0, 5], target: [0, 0, 0]), linear: true, ticks: busy) {
            Mesh(.box).material(.gloss("#ffffff", texture: ["asset": "half", "slide": ["by": [1, 0]]]))
        }.frame(width: 40, height: 40)
        """)
        let view = LoomView(document: document, frame: NSRect(x: 0, y: 0, width: 40, height: 40), trust: .app)
        view.startSources()
        view.updateNow()
        let plugin = try XCTUnwrap(view.plugin(LoomScenePlugin.self))
        func run(_ busy: Bool) {
            view.runtime.set("busy", .bool(busy))
            view.updateNow()
            for _ in 0..<6 { plugin.tick(0.05) }
        }
        run(true)
        XCTAssertEqual(plugin.stats.ticks, 6)
        run(false)
        XCTAssertEqual(plugin.stats.ticks, 6)
        XCTAssertFalse(plugin.ticking)
        XCTAssertTrue(plugin.wantsClock)
        run(true)
        XCTAssertEqual(plugin.stats.ticks, 12)
        XCTAssertEqual(try XCTUnwrap(view.runtime.value(of: "elapsed")?.asDouble), 0.6, accuracy: 0.001)
    }

    func testOnlyAppDocumentsGetPictures() throws {
        XCTAssertEqual(try shot("Emitter3D(image: \"spark\", rate: 1, life: 9, velocity: 0, size: 0.5, warmUp: 1.5)", trust: .untrusted).centre, [0, 0, 0, 0])
    }
}
