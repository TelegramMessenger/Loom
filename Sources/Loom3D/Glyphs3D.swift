import AppKit
import CoreText
import LoomCore
import Metal
import simd

struct GlyphGPU {
    var cellFillGrain = F4.zero
    var countSparseInk = F4.zero
    var codes = SIMD4<UInt32>(repeating: 0)
}

struct GlyphMaterial3D: Hashable {
    var glyphs: [UInt8]
    var cell: SIMD2<Float>
    var fill: Float
    var grain: Float
    var sparse: Float
    var ink: Float
    var water = false
    var ripples: [String] = []

    struct Alphabet {
        let glyphs: String
        let scale: Float
        let fill: Float
        let sparse: Float
    }

    static let maxGlyphs = 16
    static let maxPerScene = 64
    static let baseCell = SIMD2<Float>(0.105, 0.15)
    static let alphabets: [String: Alphabet] = [
        "stone": Alphabet(glyphs: "##ooo+++::", scale: 1, fill: 0.08, sparse: 0),
        "foliage": Alphabet(glyphs: "//\\\\Y", scale: 1.35, fill: 0.045, sparse: 0.28),
        "cloth": Alphabet(glyphs: "======+++", scale: 0.62, fill: 0.08, sparse: 0),
        "metal": Alphabet(glyphs: "===##", scale: 0.62, fill: 0.08, sparse: 0),
        "soil": Alphabet(glyphs: "..,,::'`-~", scale: 1, fill: 0.07, sparse: 0.3),
        "wood": Alphabet(glyphs: "==-=-=|:", scale: 1, fill: 0.08, sparse: 0),
        "skin": Alphabet(glyphs: "::..o", scale: 0.62, fill: 0.3, sparse: 0.15),
    ]

    static func printable(_ s: String) -> [UInt8] {
        Array(s.utf8.filter { $0 >= 32 && $0 < 127 }.prefix(maxGlyphs))
    }

    init(_ record: LoomRecord?) {
        let name = record?["alphabet"]?.asString ?? "stone"
        let preset = Self.alphabets[name]
        var glyphs = preset.map { Self.printable($0.glyphs) } ?? Self.printable(name)
        if glyphs.isEmpty || !glyphs.contains(where: { $0 != 32 }) { glyphs = Self.printable(Self.alphabets["stone"]!.glyphs) }
        self.glyphs = glyphs
        let scale = Scene3DModel.float(record?["scale"], 1).clamped(0.05...20)
        cell = Self.baseCell * (preset?.scale ?? 1) * scale
        fill = Scene3DModel.float(record?["fill"], preset?.fill ?? 0.08).clamped(0...1)
        grain = Scene3DModel.float(record?["grain"], 0.3).clamped(0...1)
        sparse = preset?.sparse ?? 0
        ink = Scene3DModel.float(record?["ink"], 1.35).clamped(0.5...4)
    }

    init(water record: LoomRecord?) {
        self.init(record.map { r -> LoomRecord in
            var fields: [String: Value] = [:]
            for key in r.keys { fields[key] = r[key] }
            if fields["alphabet"] == nil { fields["alphabet"] = .string("-") }
            if fields["ink"] == nil { fields["ink"] = .double(1) }
            return LoomRecord(fields)
        } ?? LoomRecord(["alphabet": .string("-"), "ink": .double(1)]))
        water = true
        cell = SIMD2<Float>(0.18, 0.22) * Scene3DModel.float(record?["scale"], 1).clamped(0.05...20)
        sparse = 0
        ripples = (record?["ripples"]?.asList ?? []).compactMap { $0.asString }.filter { !$0.isEmpty }.prefix(Self.maxRipples).map { String($0.prefix(200)) }
    }

    static let maxRipples = 4

    var gpu: GlyphGPU {
        var codes = SIMD4<UInt32>(repeating: 0)
        for (k, g) in glyphs.prefix(Self.maxGlyphs).enumerated() {
            codes[k >> 2] |= UInt32(g) << UInt32((k & 3) * 8)
        }
        return GlyphGPU(cellFillGrain: F4(cell.x, cell.y, fill, grain), countSparseInk: F4(Float(glyphs.count), sparse, ink, water ? 1 : 0), codes: codes)
    }
}

final class GlyphAtlas3D {
    static let slot = SIMD2<Int>(40, 64)
    static let first: UInt8 = 33
    static let count = 94
    let texture: MTLTexture
    let sampler: MTLSamplerState

    init?(device: MTLDevice) {
        let w = Self.slot.x, h = Self.slot.y
        let levels = Int(log2(Double(max(w, h)))) + 1
        let d = MTLTextureDescriptor()
        d.textureType = .type2DArray
        d.pixelFormat = .r8Unorm
        d.width = w
        d.height = h
        d.arrayLength = Self.count
        d.mipmapLevelCount = levels
        d.usage = .shaderRead
        d.storageMode = .managed
        guard let texture = device.makeTexture(descriptor: d) else { return nil }
        let s = MTLSamplerDescriptor()
        s.minFilter = .linear
        s.magFilter = .linear
        s.mipFilter = .linear
        s.maxAnisotropy = 4
        s.sAddressMode = .clampToEdge
        s.tAddressMode = .clampToEdge
        guard let sampler = device.makeSamplerState(descriptor: s) else { return nil }
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        let probe = AsciiGlyphAtlas.font(size: 10, bold: false)
        var probeGlyph: [CGGlyph] = [0]
        var advances: [CGSize] = [.zero]
        _ = CTFontGetGlyphsForCharacters(probe, Array("M".utf16), &probeGlyph, 1)
        CTFontGetAdvancesForGlyphs(probe, .horizontal, probeGlyph, &advances, 1)
        let advanceEm = max(0.4, advances[0].width / 10)
        let lineEm = max(0.8, (CTFontGetAscent(probe) + CTFontGetDescent(probe)) / 10)
        let size = max(1, min(CGFloat(w) * 0.86 / advanceEm, CGFloat(h) * 0.94 / lineEm))
        let font = AsciiGlyphAtlas.font(size: size, bold: false)
        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
        let baseline = ((CGFloat(h) - ascent - descent) / 2 + descent).rounded()
        context.setShouldAntialias(true)
        context.setShouldSmoothFonts(false)
        for layer in 0..<Self.count {
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: w, height: h))
            context.setFillColor(gray: 1, alpha: 1)
            let units = Array(String(UnicodeScalar(Self.first + UInt8(layer))).utf16)
            var glyph: [CGGlyph] = [0]
            if CTFontGetGlyphsForCharacters(font, units, &glyph, 1) {
                var advance: [CGSize] = [.zero]
                CTFontGetAdvancesForGlyphs(font, .horizontal, glyph, &advance, 1)
                CTFontDrawGlyphs(font, glyph, [CGPoint(x: (CGFloat(w) - advance[0].width) / 2, y: baseline)], 1, context)
            }
            guard let image = context.makeImage(), let data = image.dataProvider?.data as Data?, image.bytesPerRow >= w, data.count >= image.bytesPerRow * h else { return nil }
            var pixels = [UInt8](repeating: 0, count: w * h)
            for y in 0..<h {
                for x in 0..<w { pixels[y * w + x] = data[y * image.bytesPerRow + x] }
            }
            var lw = w, lh = h
            for level in 0..<levels {
                texture.replace(region: MTLRegionMake2D(0, 0, lw, lh), mipmapLevel: level, slice: layer, withBytes: pixels, bytesPerRow: lw, bytesPerImage: lw * lh)
                guard level + 1 < levels else { break }
                let nw = max(1, lw / 2), nh = max(1, lh / 2)
                var next = [UInt8](repeating: 0, count: nw * nh)
                for y in 0..<nh {
                    for x in 0..<nw {
                        let x0 = min(lw - 1, x * 2), x1 = min(lw - 1, x * 2 + 1), y0 = min(lh - 1, y * 2), y1 = min(lh - 1, y * 2 + 1)
                        let sum = Int(pixels[y0 * lw + x0]) + Int(pixels[y0 * lw + x1]) + Int(pixels[y1 * lw + x0]) + Int(pixels[y1 * lw + x1])
                        next[y * nw + x] = UInt8((sum + 2) / 4)
                    }
                }
                pixels = next
                lw = nw
                lh = nh
            }
        }
        self.texture = texture
        self.sampler = sampler
    }
}

struct GrassCard {
    var x: Float
    var y: Float
    var z: Float
    var height: Float
    var color: UInt32
    var glyph: UInt32
}

final class GlyphGrass3D {
    static let defaultGlyphs = "/\\|"
    static let defaultColors: [UInt32] = [0x4A8A5F, 0x5AA37A, 0x40734C]
    static let maxShapes = 64
    let spec: Value
    let cards: [GrassCard]
    let lo: F3
    let hi: F3
    let sway: Float
    private var buffer: MTLBuffer?

    static func cardBudget(_ trust: LoomTrust) -> Int {
        switch trust {
        case .untrusted: return 20_000
        case .user: return 80_000
        case .app: return 250_000
        }
    }

    init(spec: Value, budget: Int) {
        self.spec = spec
        let r: LoomRecord
        if case let .record(rec) = spec { r = rec } else { r = LoomRecord([:]) }
        let area = r["area"]?.asList ?? []
        let width = Scene3DModel.float(area.first, 10).clamped(0.1...1000)
        let depth = Scene3DModel.float(area.count > 1 ? area[1] : area.first, width).clamped(0.1...1000)
        let density = Scene3DModel.float(r["density"], 8).clamped(0...400)
        let height = Scene3DModel.float(r["height"], 0.35).clamped(0.02...10)
        sway = Scene3DModel.float(r["sway"], 1).clamped(0...4)
        let patches = Scene3DModel.float(r["patches"], 0.35).clamped(0...0.95)
        let seed = UInt32(truncatingIfNeeded: Int(Scene3DModel.float(r["seed"], 1)))
        var glyphs = GlyphMaterial3D.printable(r["glyphs"]?.asString ?? Self.defaultGlyphs).filter { $0 > 32 }
        if glyphs.isEmpty { glyphs = Array(Self.defaultGlyphs.utf8) }
        var colors = (r["colors"]?.asList ?? []).prefix(8).map { Scene3DModel.color($0, 0xFF5F_8A4A) }
        if colors.isEmpty { colors = Self.defaultColors.map { Scene3DModel.color(.int(Int($0)), 0xFF5F_8A4A) } }
        let holes: [F3] = (r["holes"]?.asList ?? []).prefix(Self.maxShapes).compactMap { v in
            guard let l = v.asList, l.count >= 3 else { return nil }
            return F3(Scene3DModel.float(l[0], 0), Scene3DModel.float(l[1], 0), max(0, Scene3DModel.float(l[2], 0)))
        }
        let paths: [(SIMD2<Float>, SIMD2<Float>, Float)] = (r["paths"]?.asList ?? []).prefix(Self.maxShapes).compactMap { v in
            guard let l = v.asList, l.count >= 5 else { return nil }
            return (SIMD2(Scene3DModel.float(l[0], 0), Scene3DModel.float(l[1], 0)), SIMD2(Scene3DModel.float(l[2], 0), Scene3DModel.float(l[3], 0)), max(0, Scene3DModel.float(l[4], 0)))
        }
        let cap = max(0, budget)
        var step = density > 0 ? 1 / density.squareRoot() : 0
        if step > 0, Double(width / step) * Double(depth / step) > Double(cap) * 4 {
            step = (width * depth / Float(cap * 4)).squareRoot()
        }
        var out: [GrassCard] = []
        if step > 0, cap > 0 {
            let nx = Int(width / step), nz = Int(depth / step)
            out.reserveCapacity(min(cap, nx * nz))
            func hash(_ x: Int, _ z: Int, _ salt: UInt32) -> UInt32 {
                var h = UInt32(truncatingIfNeeded: x) &* 0x8DA6_B343 &+ UInt32(truncatingIfNeeded: z) &* 0xD816_3841 &+ (seed ^ salt) &* 0xCB1A_B31F
                h ^= h >> 15; h = h &* 0x2C1B_3C6D; h ^= h >> 12; h = h &* 0x297A_2D39; h ^= h >> 15
                return h
            }
            func unit(_ h: UInt32) -> Float { Float(h & 0xFFFF) / 65535 }
            func noise(_ x: Float, _ z: Float) -> Float {
                let ix = Int(x.rounded(.down)), iz = Int(z.rounded(.down))
                let fx = x - Float(ix), fz = z - Float(iz)
                let sx = fx * fx * (3 - 2 * fx), sz = fz * fz * (3 - 2 * fz)
                let a = unit(hash(ix, iz, 77)), b = unit(hash(ix + 1, iz, 77)), c = unit(hash(ix, iz + 1, 77)), d = unit(hash(ix + 1, iz + 1, 77))
                return (a + (b - a) * sx) + ((c + (d - c) * sx) - (a + (b - a) * sx)) * sz
            }
            outer: for iz in 0..<nz {
                for ix in 0..<nx {
                    let h = hash(ix, iz, 1)
                    let x = -width / 2 + (Float(ix) + unit(h)) * step
                    let z = -depth / 2 + (Float(iz) + unit(h >> 16)) * step
                    let edge = 0.85 + 0.3 * unit(hash(ix, iz, 5))
                    if patches > 0, noise(x / 3, z / 3) * 0.7 + noise(x / 1.1 + 31, z / 1.1 + 17) * 0.3 < patches { continue }
                    if holes.contains(where: { simd_length(SIMD2(x - $0.x, z - $0.y)) < $0.z * edge }) { continue }
                    if paths.contains(where: { a, b, w in
                        let p = SIMD2(x, z), ab = b - a
                        let t = simd_dot(ab, ab) > 0 ? (simd_dot(p - a, ab) / simd_dot(ab, ab)).clamped(0...1) : 0
                        return simd_length(p - (a + ab * t)) < w / 2 * edge
                    }) { continue }
                    let g = hash(ix, iz, 9)
                    let tint = 0.8 + 0.35 * unit(g >> 16)
                    let base = colors[Int(g >> 8) % colors.count]
                    let shaded = UInt32(min(255, Float(base & 255) * tint)) | UInt32(min(255, Float((base >> 8) & 255) * tint)) << 8 | UInt32(min(255, Float((base >> 16) & 255) * tint)) << 16 | 0xFF00_0000
                    out.append(GrassCard(x: x, y: 0, z: z, height: height * (0.65 + 0.7 * unit(hash(ix, iz, 3))), color: shaded,
                                         glyph: UInt32(glyphs[Int(g & 0xFF) % glyphs.count]) | (g & 0xFF00_0000)))
                    if out.count >= cap { break outer }
                }
            }
        }
        cards = out
        lo = F3(-width / 2 - height, 0, -depth / 2 - height)
        hi = F3(width / 2 + height, height * 1.4, depth / 2 + height)
    }

    func gpu(_ device: MTLDevice) -> MTLBuffer? {
        if let buffer { return buffer }
        guard !cards.isEmpty else { return nil }
        buffer = device.makeBuffer(bytes: cards, length: cards.count * MemoryLayout<GrassCard>.stride, options: .storageModeShared)
        return buffer
    }
}
