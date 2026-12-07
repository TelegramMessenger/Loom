import XCTest
import AppKit
import ImageIO
import Metal

@testable import Loom3D
@testable import LoomUI
import LoomCompiler
import LoomCore
import LoomGalleryDemos
import LoomTools

final class Ascii3DTests: XCTestCase {
    override func setUp() {
        Loom3D.install()
    }

    func scene3d(_ source: String) throws -> LoomRecord {
        let doc = try LoomCompiler.compile(source)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 200, height: 120), trust: .app)
        Loom3D.headless = true
        defer { Loom3D.headless = false }
        view.updateNow()
        let plugin = try XCTUnwrap(view.plugin(LoomScenePlugin.self))
        return try XCTUnwrap(plugin.configValue.asRecord)
    }

    func testAsciiModifierBecomesPartOfTheSceneRecord() throws {
        let record = try scene3d("""
        Scene3D {
            Mesh(.box).ascii(.water)
        }.ascii(cell: [8, 12], ramp: " .:#", edges: false, palette: ["#ff0000", "#00ff00"], hueShift: 0.3, fog: [4, 20], stars: 0.05).frame(width: 200, height: 120)
        """)
        let ascii = try XCTUnwrap(record["ascii"]?.asRecord)
        XCTAssertEqual(ascii["ramp"]?.asString, " .:#")
        XCTAssertEqual(ascii["edges"], .bool(false))
        let config = try XCTUnwrap(Ascii3DConfig(record["ascii"]))
        XCTAssertEqual(config.cell, SIMD2(8, 12))
        XCTAssertEqual(config.palette.count, 2)
        XCTAssertEqual(config.fog, SIMD2(4, 20))
        XCTAssertFalse(config.edges)
        XCTAssertEqual(config.hueShift, 0.3, accuracy: 1e-6)
    }

    func testAsciiCanBeSwitchedOffByState() throws {
        let off = try scene3d("""
        state on = false
        Scene3D(background: "#000000") { Mesh(.box) }.ascii(on).frame(width: 200, height: 120)
        """)
        XCTAssertNil(Ascii3DConfig(off["ascii"]))
        let on = try scene3d("""
        Scene3D(background: "#000000") { Mesh(.box) }.ascii().frame(width: 200, height: 120)
        """)
        XCTAssertNotNil(Ascii3DConfig(on["ascii"]))
    }

    func testConfigClampsEveryValue() {
        let raw: Value = .record(LoomRecord([
            "cell": .list([.double(1), .double(500)]), "ramp": .string(String(repeating: "#", count: 80)),
            "palette": .list(Array(repeating: .string("#ffffff"), count: 40)), "hueShift": .double(9), "stars": .double(3),
            "exposure": .double(.infinity), "shade": .double(-2), "glow": .double(100), "fog": .list([.double(30), .double(2)]),
        ]))
        let c = Ascii3DConfig(raw)!
        XCTAssertEqual(c.cell, SIMD2(4, 48))
        XCTAssertEqual(c.ramp.count, Ascii3DConfig.maxRamp)
        XCTAssertEqual(c.palette.count, Ascii3DConfig.maxPalette)
        XCTAssertEqual(c.hueShift, 1)
        XCTAssertEqual(c.stars, 0.25)
        XCTAssertEqual(c.exposure, 1)
        XCTAssertEqual(c.shade, 0)
        XCTAssertEqual(c.glow, 4)
        XCTAssertGreaterThan(c.fog!.y, c.fog!.x)
        XCTAssertNil(Ascii3DConfig(.bool(false)))
        XCTAssertNil(Ascii3DConfig(.null))
        XCTAssertNotNil(Ascii3DConfig(.bool(true)))
    }

    func testNodeStylesReachTheInstanceBits() throws {
        let doc = try LoomCompiler.compile("""
        Scene3D(shadows: false) {
            Mesh(.box).id("w").ascii(.water)
            Mesh(.box).id("g").ascii(.grass)
            Mesh(.box).id("l").ascii(.glow)
            Mesh(.box).id("p").ascii(.plain)
            Mesh(.box).id("s")
        }.ascii().frame(width: 100, height: 100)
        """)
        Loom3D.headless = true
        defer { Loom3D.headless = false }
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 100, height: 100), trust: .app)
        view.updateNow()
        let scene = try XCTUnwrap(view.plugin(LoomScenePlugin.self)?.scene)
        XCTAssertEqual(scene.node("w")?.asciiStyle, AsciiNodeStyle.water.rawValue)
        XCTAssertEqual(scene.node("g")?.asciiStyle, AsciiNodeStyle.grass.rawValue)
        XCTAssertEqual(scene.node("l")?.asciiStyle, AsciiNodeStyle.glow.rawValue)
        XCTAssertEqual(scene.node("p")?.asciiStyle, AsciiNodeStyle.plain.rawValue)
        XCTAssertEqual(scene.node("s")?.asciiStyle, 0)
        XCTAssertTrue(view.plugin(LoomScenePlugin.self)?.asciiAnimating ?? false)
    }

    func testCompileErrors() {
        let cases: [(String, String)] = [
            ("Scene3D { Mesh(.box) }.ascii(cells: [6, 10])", "unknown .ascii argument cells"),
            ("Scene3D { Mesh(.box) }.ascii(cell: [6])", "[width, height]"),
            ("Scene3D { Mesh(.box) }.ascii(cell: [2, 10])", "4…32"),
            ("Scene3D { Mesh(.box) }.ascii(ramp: \"\")", "1…24 glyphs"),
            ("Scene3D { Mesh(.box) }.ascii(edgeGlyphs: \"|-\")", "4 glyphs"),
            ("Scene3D { Mesh(.box) }.ascii().ascii()", "one .ascii"),
            ("Scene3D { Mesh(.box).ascii(.lava) }", "one style"),
            ("Scene3D { Mesh(.box).ascii(style: .water) }", "one style"),
        ]
        for (source, message) in cases {
            XCTAssertThrowsError(try LoomCompiler.compile(source), source) { error in
                XCTAssertTrue("\(error)".contains(message), "\(source): \(error)")
            }
        }
    }

    func testGlyphSetKeepsOnlyGlyphsTheFontHas() {
        var config = Ascii3DConfig()
        config.ramp = " .:😀#\u{1FB00}@"
        config.edgeGlyphs = "|😀-\\"
        let font = AsciiGlyphAtlas.font(size: 12, bold: false)
        let set = AsciiGlyphAtlas.glyphSet(config, font: font)
        XCTAssertEqual(String(set.ramp), " .:#@")
        XCTAssertEqual(set.edges, ["|", " ", "-", "\\"])
        XCTAssertLessThanOrEqual(set.all.count, 64)
    }

    func testGlyphAtlasDrawsInkForVisibleGlyphs() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is unavailable") }
        var config = Ascii3DConfig()
        config.ramp = " @"
        let atlas = try XCTUnwrap(AsciiGlyphAtlas(device: device, slot: SIMD2(12, 20), config: config))
        let width = atlas.texture.width, height = atlas.texture.height
        var bytes = [UInt8](repeating: 0, count: width * height)
        atlas.texture.getBytes(&bytes, bytesPerRow: width, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        func ink(_ slot: Int) -> Int {
            var total = 0
            for y in 0..<height { for x in slot * 12..<(slot + 1) * 12 { total += Int(bytes[y * width + x]) } }
            return total
        }
        XCTAssertEqual(ink(0), 0)
        XCTAssertGreaterThan(ink(1), 12 * 20 * 255 / 8)
    }

    static func render(_ source: String, size: CGSize, time: Double = 0, trust: LoomTrust = .app) throws -> (pixels: [UInt8], width: Int, height: Int, plugin: LoomScenePlugin, cpuMs: Double)? {
        let doc = try LoomCompiler.compile(source)
        let view = LoomView(document: doc, frame: NSRect(origin: .zero, size: size), trust: trust)
        view.startSources()
        view.updateNow()
        guard let plugin = view.plugin(LoomScenePlugin.self), let renderer = plugin.renderer else { return nil }
        for _ in 0..<200 where plugin.scene.hasTerrainWork {
            _ = plugin.scene.prepareTerrainHeights()
            plugin.scene.buildTerrainChunks()
            Thread.sleep(forTimeInterval: 0.01)
        }
        plugin.scene.time = time
        let scale: CGFloat = 2
        let width = Int(size.width * scale), height = Int(size.height * scale)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        guard let texture = renderer.metal.device.makeTexture(descriptor: descriptor) else { return nil }
        plugin.render(dt: 0, snapshot: texture)
        let t0 = DispatchTime.now().uptimeNanoseconds
        plugin.render(dt: 0, snapshot: texture)
        let cpuMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return (pixels, width, height, plugin, cpuMs)
    }

    static func writePNG(_ pixels: [UInt8], width: Int, height: Int, to url: URL) {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
    }

    func testAsciiFrameIsDrawnAsGlyphCells() throws {
        let source = """
        Scene3D(camera: .perspective(fov: 40, position: [0, 3, 6], target: [0, 0.5, 0]), background: "#101420") {
            Light(.ambient, intensity: 0.4)
            Light(.directional, intensity: 1.1, direction: [-0.5, -1, -0.4])
            Mesh(.plane).size([20, 1, 20]).color("#6f8f45").ascii(.grass)
            Mesh(.box).size([1.6, 1.6, 1.6]).position([0, 0.8, 0]).color("#d8c7a4")
            Mesh(.box).size([0.6, 0.6, 0.1]).position([0, 0.9, 0.81]).material(.unlit("#ffcc66")).ascii(.glow)
        }.ascii(cell: [6, 10], stars: 0.1).frame(width: 240, height: 160)
        """
        guard let ascii = try Self.render(source, size: CGSize(width: 240, height: 160)) else { throw XCTSkip("Metal is unavailable") }
        let plain = try XCTUnwrap(try Self.render(source.replacingOccurrences(of: ".ascii(cell: [6, 10], stars: 0.1)", with: ""), size: CGSize(width: 240, height: 160)))
        XCTAssertNotEqual(ascii.pixels, plain.pixels)
        let renderer = try XCTUnwrap(ascii.plugin.renderer?.ascii)
        XCTAssertEqual(renderer.cellPixels, SIMD2(12, 20))
        XCTAssertEqual(renderer.grid, SIMD2(40, 16))
        var cellsWithTwoTones = 0
        for cy in 0..<16 {
            for cx in 0..<40 {
                var lo = 255, hi = 0
                for y in cy * 20..<min(320, cy * 20 + 20) {
                    for x in cx * 12..<min(480, cx * 12 + 12) {
                        let g = Int(ascii.pixels[(y * 480 + x) * 4 + 1])
                        lo = min(lo, g)
                        hi = max(hi, g)
                    }
                }
                if hi - lo > 40 { cellsWithTwoTones += 1 }
            }
        }
        XCTAssertGreaterThan(cellsWithTwoTones, 100, "glyph cells mix a foreground and a background colour")
        XCTAssertLessThanOrEqual(renderer.textureBytes, 8 << 20)
    }

    func testAsciiTexturesStayInsideTheUntrustedBudget() throws {
        let source = """
        Scene3D(background: "#000000") { Mesh(.box) }.ascii(cell: [4, 6]).frame(width: 1400, height: 900)
        """
        guard let result = try Self.render(source, size: CGSize(width: 1400, height: 900), trust: .untrusted) else { throw XCTSkip("Metal is unavailable") }
        let renderer = try XCTUnwrap(result.plugin.renderer)
        let ascii = try XCTUnwrap(renderer.ascii)
        XCTAssertLessThanOrEqual(ascii.textureBytes, SceneLimits.forTrust(.untrusted).textureBytes)
        XCTAssertGreaterThan(ascii.grid.x, 0)
    }

    func testRenderGalleryFarmFrames() throws {
        guard let directory = ProcessInfo.processInfo.environment["LOOM_ASCII_SHOTS"] else { throw XCTSkip("set LOOM_ASCII_SHOTS=<folder> to write frames") }
        let base: String
        if let path = ProcessInfo.processInfo.environment["LOOM_ASCII_SOURCE"] {
            base = try String(contentsOfFile: path, encoding: .utf8)
        } else {
            base = try XCTUnwrap(LoomGallery.page("ascii-farm")).source
        }
        let width = Double(ProcessInfo.processInfo.environment["LOOM_ASCII_WIDTH"] ?? "") ?? 1100
        let variants: [(String, [(String, String)], Double)] = [
            ("golden", [], 1.0),
            ("dusk", [("state night = 0.0", "state night = 0.5"), ("state goal = 0.0", "state goal = 0.5"), ("state walk = 0.0", "state walk = 1.4")], 2.0),
            ("night", [("state night = 0.0", "state night = 1.0"), ("state goal = 0.0", "state goal = 1.0"), ("state walk = 0.0", "state walk = 2.6")], 3.0),
            ("night-close", [("state night = 0.0", "state night = 1.0"), ("state goal = 0.0", "state goal = 1.0"), ("state dist = 27.0", "state dist = 15.0"), ("state yaw = 38.0", "state yaw = 70.0"), ("state walk = 0.0", "state walk = 0.9")], 4.0),
            ("golden-plain", [("state ascii = true", "state ascii = false")], 1.0),
        ]
        var report: [String] = []
        for (name, replacements, time) in variants {
            var source = base
            for (a, b) in replacements { source = source.replacingOccurrences(of: a, with: b) }
            source = source.replacingOccurrences(of: ".frame(height: 560)", with: ".frame(width: \(Int(width)), height: \(Int(width * 0.62)))")
            guard let frame = try Self.render(source, size: CGSize(width: width, height: width * 0.62), time: time) else { throw XCTSkip("Metal is unavailable") }
            Self.writePNG(frame.pixels, width: frame.width, height: frame.height, to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
            let renderer = try XCTUnwrap(frame.plugin.renderer)
            var gpu: [Double] = []
            for i in 0..<12 {
                frame.plugin.scene.time = time + Double(i) / 60
                let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: frame.width, height: frame.height, mipmapped: false)
                descriptor.usage = [.renderTarget, .shaderRead]
                descriptor.storageMode = .private
                let texture = try XCTUnwrap(renderer.metal.device.makeTexture(descriptor: descriptor))
                frame.plugin.render(dt: 0, snapshot: texture)
                Thread.sleep(forTimeInterval: 0.02)
                gpu.append(renderer.lastGPUMs)
            }
            gpu.sort()
            report.append("\(name): cpu \(String(format: "%.2f", frame.cpuMs)) ms, gpu median \(String(format: "%.2f", gpu[gpu.count / 2])) ms, ascii textures \(renderer.ascii?.textureBytes ?? 0) B, grid \(renderer.ascii?.grid ?? .zero), scene \(renderer.ascii?.sceneSize ?? .zero), triangles \(renderer.stats.triangles), draws \(renderer.stats.drawCalls), device \(renderer.metal.device.currentAllocatedSize) B")
        }
        try report.joined(separator: "\n").write(toFile: URL(fileURLWithPath: directory).appendingPathComponent("report.txt").path, atomically: true, encoding: .utf8)
    }
}
