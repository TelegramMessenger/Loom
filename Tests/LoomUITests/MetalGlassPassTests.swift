import AppKit
import Metal
import XCTest
@testable import LoomCore
@testable import LoomUI

@available(macOS 11.0, *)
final class MetalGlassPassTests: XCTestCase {
    private struct Random {
        var state: UInt64

        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double((state >> 33) & 0xFFFFFF) / Double(0x1000000)
        }

        mutating func within(_ low: Double, _ high: Double) -> Double { low + (high - low) * next() }

        mutating func pick<T>(_ list: [T]) -> T { list[Int(next() * Double(list.count))] }
    }

    private struct Drawn: Equatable {
        let overlay: Data
        let composite: Data
    }

    private var pipelines: LoomMetalGlassPipelines!

    override func setUpWithError() throws {
        guard LoomShaders.isAvailable, let shared = LoomMetalGlassPipelines.shared else { throw XCTSkip("Metal glass pipelines unavailable") }
        pipelines = shared
        pipelines.purge()
    }

    override func tearDown() {
        LoomMetalGlassPipelines.forceFetchFree = false
        LoomMetalGlassPipelines.forceUncompressed = false
        pipelines?.purge()
    }

    private func plan(_ seed: Int, options: (inout MetalGlassOptions) -> Void = { _ in }) throws -> LoomMetalGlassGroup.Plan {
        var random = Random(state: UInt64(seed) &* 7919 &+ 17)
        for _ in 0..<4 { _ = random.next() }
        let dark = random.next() < 0.5, tint = random.pick([nil, nil, 0.4, 1.0]), scale = random.pick([1.0, 1.5, 2, 3])
        let recipe = MetalGlassRecipe(dark: dark, style: random.next() < 0.2 ? .clear : .regular, keyWindow: random.next() < 0.7, subdued: random.next() < 0.2, interacting: random.next() < 0.4,
                                      tint: tint.map { MetalGlassRecipe.systemBlueTint(dark: dark, alpha: $0) }, smoothness: random.pick([8, 24]))
        let elements = (0..<random.pick([1, 1, 2, 3])).map { k -> ([Double], Double) in
            let width = random.within(20, 220), height = random.within(20, 160)
            return ([40 + Double(k) * 60 + random.within(0, 5), 40 + random.within(0, 80), width, height], random.within(0, min(width, height) / 2))
        }
        var scene = recipe.scene(canvas: [500, 360], scale: scale, elements: elements)
        scene.renderOptions.targetGamma = random.pick([1.8, 2.2])
        options(&scene.renderOptions)
        var plan = try XCTUnwrap(LoomMetalGlassGroup.plan(scene, pad: 8))
        if seed % 4 == 3, elements.count == 1 {
            let frame = elements[0].0
            let local = CGRect(x: frame[0], y: frame[1], width: frame[2], height: frame[3]).offsetBy(dx: -plan.canvas.minX, dy: -plan.canvas.minY)
            plan.sdfPath = CGPath(ellipseIn: local, transform: nil)
            plan.sdfRect = local.insetBy(dx: -38, dy: -38)
            plan.sdfDark = dark
        }
        return plan
    }

    private func backdrop(_ plan: LoomMetalGlassGroup.Plan, seed: Int) throws -> MTLTexture {
        let width = plan.width, height = plan.height
        var random = Random(state: UInt64(seed) &+ 99), pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4, noisy = (x / 24 + y / 24) % 3 == 0
                pixels[i] = noisy ? UInt8(random.next() * 255) : UInt8((x + seed) % 256)
                pixels[i + 1] = noisy ? UInt8(random.next() * 255) : UInt8(y * 2 % 256)
                pixels[i + 2] = noisy ? UInt8(random.next() * 255) : UInt8((x + y) % 256)
                guard seed % 5 == 4, x % 50 < 20 else { continue }
                pixels[i + 3] = UInt8(y * 3 % 256)
                for k in 0..<3 { pixels[i + k] = min(pixels[i + k], pixels[i + 3]) }
            }
        }
        let descriptor = LoomMetalGlassPipelines.surfaceDescriptor(width, height)
        descriptor.storageMode = .managed
        let texture = try XCTUnwrap(pipelines.device.makeTexture(descriptor: descriptor))
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: pixels, bytesPerRow: width * 4)
        return texture
    }

    private func bytes(_ texture: MTLTexture) throws -> Data { try XCTUnwrap(LoomShaders.readBack(texture)?.dataProvider?.data as Data?) }

    private func draw(_ plan: LoomMetalGlassGroup.Plan, over backdrop: MTLTexture) throws -> Drawn {
        let (_, overlay) = try XCTUnwrap(LoomShaders.shared.makeStillTarget(width: plan.width, height: plan.height))
        let composite = try XCTUnwrap(pipelines.render(plan, backdrop: backdrop, overlay: overlay, keepComposite: true))
        return Drawn(overlay: try bytes(overlay), composite: try bytes(composite))
    }

    private func cachedRoles() -> Set<String> { Set(pipelines.textures.entries.keys.compactMap { $0.split(separator: "/").first.map(String.init) }) }

    func testOnePassDrawsTheBytesOfSeparatePasses() throws {
        guard pipelines.deviceFetches else { throw XCTSkip("the GPU does not read the framebuffer") }
        var kinds = Set<String>()
        for seed in 0..<48 {
            let plan = try self.plan(seed), backdrop = try self.backdrop(plan, seed: seed)
            LoomMetalGlassPipelines.forceFetchFree = true
            let separate = try draw(plan, over: backdrop)
            LoomMetalGlassPipelines.forceFetchFree = false
            let merged = try draw(plan, over: backdrop)
            XCTAssertNotEqual(merged.composite, try bytes(backdrop), "\(seed)")
            XCTAssertTrue(merged.overlay == separate.overlay, "overlay \(seed)")
            XCTAssertTrue(merged.composite == separate.composite, "composite \(seed)")
            let scene = plan.scene
            if scene.tint != nil { kinds.insert("tint") }
            if scene.contentFill != nil { kinds.insert("fill") }
            if scene.rimValues() != nil { kinds.insert("rim") }
            if plan.sdfPath != nil { kinds.insert("outline") }
            if scene.elements.count > 1 { kinds.insert("group") }
        }
        XCTAssertEqual(kinds, ["tint", "fill", "rim", "outline", "group"])
    }

    func testOnePassKeepsNoCopyOfThePictureInMemory() throws {
        guard pipelines.deviceFetches, let plan = try (0..<48).lazy.map({ try self.plan($0) }).first(where: { $0.scene.tint != nil && $0.scene.rimValues() != nil }) else { throw XCTSkip("the GPU does not read the framebuffer") }
        let backdrop = try self.backdrop(plan, seed: 1), (_, overlay) = try XCTUnwrap(LoomShaders.shared.makeStillTarget(width: plan.width, height: plan.height))
        XCTAssertNotNil(pipelines.render(plan, backdrop: backdrop, overlay: overlay, keepComposite: false))
        XCTAssertFalse(cachedRoles().contains("snapshot"))
        let composite = try XCTUnwrap(pipelines.textures.entries.first { $0.key.hasPrefix("composite/") }?.value.value)
        XCTAssertEqual(composite.storageMode, .memoryless)
        pipelines.purge()
        LoomMetalGlassPipelines.forceFetchFree = true
        XCTAssertNotNil(pipelines.render(plan, backdrop: backdrop, overlay: overlay, keepComposite: false))
        XCTAssertTrue(cachedRoles().isSuperset(of: ["snapshot", "composite"]))
        XCTAssertEqual(pipelines.textures.entries.first { $0.key.hasPrefix("composite/") }?.value.value.storageMode, .private)
    }

    func testLevelsRenderedIntoPlainTexturesAreTheLevelsOfTheKernels() throws {
        guard pipelines.compresses else { throw XCTSkip("the GPU does not compress textures") }
        let cases: [(name: String, options: (inout MetalGlassOptions) -> Void)] = [
            ("both", { _ in }),
            ("levels only", { $0.pyramidCaptureFormat = "16f" }),
            ("every size", { $0.compressionRule = false; $0.captureLossy = true }),
        ]
        for (name, options) in cases {
            for seed in 0..<12 {
                let plan = try self.plan(seed, options: options), backdrop = try self.backdrop(plan, seed: seed), pyramid = plan.pyramid
                LoomMetalGlassPipelines.forceUncompressed = true
                let computed = try draw(plan, over: backdrop)
                LoomMetalGlassPipelines.forceUncompressed = false
                pipelines.purge()
                let plain = try [MetalGlassLossyTexture.capture(width: pyramid.capSize[0], height: pyramid.capSize[1]), MetalGlassLossyTexture(width: pyramid.storedSize[0], height: pyramid.storedSize[1], mips: pyramid.mips)].map { size -> (key: String, texture: MTLTexture) in
                    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: size.width, height: size.height, mipmapped: size.mips > 1)
                    descriptor.mipmapLevelCount = size.mips
                    descriptor.usage = [.shaderRead, .renderTarget]
                    descriptor.storageMode = .private
                    let texture = try XCTUnwrap(pipelines.device.makeTexture(descriptor: descriptor))
                    _ = pipelines.textures.insert(size.key, texture, bytes: texture.allocatedSize)
                    return (size.key, texture)
                }
                let rendered = try draw(plan, over: backdrop)
                for (key, texture) in plain { XCTAssertTrue(pipelines.textures.entries[key]?.value === texture, key) }
                XCTAssertTrue(rendered == computed, "\(name) \(seed)")
            }
        }
    }
}
