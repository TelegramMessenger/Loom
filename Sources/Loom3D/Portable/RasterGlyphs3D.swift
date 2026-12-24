import Foundation
import LoomSIMD

final class RasterGlyphs3D {
    struct Vertex {
        var point: F3
        let normal: F3
        var card: UInt32 = 0
    }

    private weak var scene: Scene3DModel?
    private var version = -1
    private var table: [GlyphGPU] = []
    private var masks = [RasterGlyphMask3D?](repeating: nil, count: 3 * 256)
    private var vertices: [Vertex] = []
    private(set) var time = 0.0
    private var wind = SIMD2<Float>.zero
    private var strength = 1.0
    private var turns = 0.0
    private var gust = 1.0
    private(set) var frost: Float = 0, wetness: Float = 0

    var bytes: Int {
        vertices.capacity * MemoryLayout<Vertex>.stride + masks.capacity * MemoryLayout<RasterGlyphMask3D?>.stride
            + masks.reduce(0) { $0 + ($1?.bytes ?? 0) }
    }

    func begin(_ model: Scene3DModel, _ view: SceneView3D, mask: SceneDriver3D.GlyphProvider) {
        vertices.removeAll(keepingCapacity: true)
        let flat = F3(model.wind.x, 0, model.wind.z), speed = simd_length(flat)
        wind = speed > 1e-3 ? SIMD2(flat.x, flat.z) / speed : SIMD2(0.94, 0.34)
        let factor = speed > 1e-3 ? Double(min(2, 0.4 + speed * 0.3)) : 1
        frost = view.frost
        wetness = view.wetness
        let dt = model.time - time
        if scene === model, dt >= 0, dt < 5 {
            let ease = 1 - exp(-dt / 0.6)
            strength += (factor - strength) * ease
            gust += (Double(view.gust) - gust) * ease
            turns += 0.55 * strength * gust * dt
        } else {
            strength = factor
            gust = Double(view.gust)
            turns = 0.55 * strength * gust * model.time
        }
        time = model.time
        guard scene !== model || version != model.glyphTableVersion else { return }
        if scene !== model { masks = Array(repeating: nil, count: masks.count) }
        scene = model
        version = model.glyphTableVersion
        table = model.glyphTable
        let extended = model.glyphCodes.scalars
        for g in table where g.countSparseInk.w < 4 {
            for i in 0..<Int(g.countSparseInk.x) {
                let slot = Self.slot(g, i)
                guard masks[slot] == nil else { continue }
                let code = slot & 255, index = code - GlyphCodes3D.firstExtended
                let value = extended.indices.contains(index) ? extended[index] : UInt32(code)
                guard code > 32, code < 127 || extended.indices.contains(index), let scalar = Unicode.Scalar(value) else { continue }
                masks[slot] = RasterGlyphMask3D(mask(String(scalar), RasterGlyphMask3D.width, RasterGlyphMask3D.height, .surface(weight: slot >> 8)))
            }
        }
    }

    static func slot(_ g: GlyphGPU, _ index: Int) -> Int {
        let code = (g.codes[index >> 2] >> ((index & 3) * 8)) & 255
        return Int(code) + 256 * min(2, Int(g.countSparseInk.w))
    }

    static func hash(_ x: UInt32, _ y: UInt32) -> UInt32 {
        var h = x &* 0x8da6b343 &+ y &* 0xd8163841
        h = (h ^ (h >> 15)) &* 0x2c1b3c6d
        h = (h ^ (h >> 12)) &* 0x297a2d39
        return h ^ (h >> 15)
    }

    func gust(_ world: F4) -> Double {
        let phase = (world.x * wind.x + world.z * wind.y) * 0.8
        let t = Float(time.truncatingRemainder(dividingBy: 4096))
        let a = Float.pi * 2 * 847 / 4096, b = Float.pi * 2 * 1890 / 4096
        let wave = -0.3 / a * cos(a * t - phase) - 0.15 / b * cos(b * t - phase * 1.7 + world.x * 0.3)
        return turns + strength * gust * Double(wave)
    }

    func ink(_ g: GlyphGPU, _ hash: UInt32, _ uv: SIMD2<Float>, _ dx: SIMD2<Float>, _ dy: SIMD2<Float>) -> Float {
        let index = Int(((hash & 65535) * UInt32(g.countSparseInk.x)) >> 16)
        return masks[Self.slot(g, index)]?.ink(uv, dx, dy) ?? 0
    }

    func append(_ v: Vertex) -> Int {
        vertices.append(v)
        return vertices.count - 1
    }

    func mixed(_ a: Int, _ b: Int, _ t: Float) -> Int {
        let x = vertices[a], y = vertices[b]
        return append(Vertex(point: x.point + (y.point - x.point) * t, normal: x.normal + (y.normal - x.normal) * t, card: x.card))
    }

    func cutout(_ index: Int) -> Bool { table.indices.contains(index) && table[index].extra.x > 0 }

    func triangle(_ a: Int, _ b: Int, _ c: Int, _ surface: RasterSurface3D) -> RasterGlyphTriangle3D? {
        guard table.indices.contains(surface.glyph), a >= 0, b >= 0, c >= 0 else { return nil }
        return RasterGlyphTriangle3D(atlas: self, g: table[surface.glyph], motion: surface.motion, a: vertices[a], b: vertices[b], c: vertices[c])
    }
}

struct RasterGlyphTriangle3D {
    let atlas: RasterGlyphs3D
    let g: GlyphGPU
    let motion: Float
    let a: RasterGlyphs3D.Vertex, b: RasterGlyphs3D.Vertex, c: RasterGlyphs3D.Vertex

    func covers(_ weights: F3, _ t: RasterTriangle3D, _ frame: RasterFrame3D) -> Bool {
        let sum = weights.sum()
        guard sum > 0 else { return false }
        let w = weights / sum
        var world = F4.zero, normal = F4.zero
        if g.live.z > 0 || g.extra.z > 0 {
            let a = frame.vertices[Int(t.a)], b = frame.vertices[Int(t.b)], c = frame.vertices[Int(t.c)]
            world = F4(a.world * w.x + b.world * w.y + c.world * w.z, 0)
            normal = F4(a.normal * w.x + b.normal * w.y + c.normal * w.z, 0)
        }
        return sample(w, t.weightX / sum, t.weightY / sum, world: world, normal: normal, light: frame.light).ink >= g.extra.x
    }

    func color(_ mark: (ink: Float, grain: Float), _ light: RasterLight3D, _ surface: RasterSurface3D, base: F4, occlusion: Float, world: F4, normal: F4, turned: Bool) -> F4 {
        let stroke = base * mark.grain, fill = g.cellFillGrain.z
        var albedo = stroke * (fill + (g.countSparseInk.z - fill) * mark.ink)
        if atlas.frost > 0 || atlas.wetness > 0 {
            let up = min(1, max(0, RasterLight3D.unit(normal).y * 1.5 - 0.3))
            albedo += (F4(repeating: 0.92) - albedo) * (atlas.frost * up * mark.ink)
            albedo *= 1 - 0.28 * atlas.wetness * (0.4 + 0.6 * up)
        }
        let lit = light.color(surface, base: albedo, occlusion: occlusion, world: world, normal: turned ? -normal : normal)
        var result = light.fogged(lit, at: world)
        if atlas.wetness > 0 {
            let n = RasterLight3D.unit(normal), view = RasterLight3D.unit(light.eye - world)
            let reflected = n * (2 * RasterLight3D.dot(n, view)) - view
            let spec = pow(max(0, RasterLight3D.dot(reflected, light.towardsSun)), 40)
            let sheen = light.sun * (spec * 0.3 * atlas.wetness * max(0, n.y))
            let capped = pointwiseMin(sheen, result * 0.3), room = pointwiseMax(F4.zero, 1 - result)
            result += capped * room / pointwiseMax(room + capped, F4(repeating: 1e-3))
        }
        if g.extra.y > 0, mark.ink > 0 {
            result = pointwiseMax(result, light.fogged(stroke * g.extra.y, at: world) * mark.ink)
        }
        return result
    }

    private static func pick(_ hash: UInt32, _ slot: UInt32) -> UInt32 {
        var x = hash ^ (slot &* 0x9e3779b9)
        x = (x ^ (x >> 16)) &* 0x7feb352d
        return x ^ (x >> 15)
    }

    private func liveInk(_ hash: UInt32, _ uv: SIMD2<Float>, _ dx: SIMD2<Float>, _ dy: SIMD2<Float>, _ world: F4, _ normal: F4, _ light: RasterLight3D) -> Float {
        let idle = atlas.time * Double(g.live.x) + Double((hash >> 8) & 255) / 255
        var driven = Double((hash >> 12) & 255) / 255 + Double(motion * g.live.y)
        if g.live.z > 0 { driven += atlas.gust(world) * Double(g.live.z) }
        if g.extra.z > 0 { driven += Double(light.glyphLevel(world, normal) * g.extra.z) }
        guard let rests = Int64(exactly: floor(idle)), let turns = Int64(exactly: floor(driven)) else { return 0 }
        let slot = UInt32(truncatingIfNeeded: rests) &+ UInt32(truncatingIfNeeded: turns) &* 7919
        let now = atlas.ink(g, Self.pick(hash, slot), uv, dx, dy)
        let fade = min(g.live.x * 0.06, 0.5), t = Float(idle - floor(idle))
        guard t < fade else { return now }
        let old = atlas.ink(g, Self.pick(hash, slot &- 1), uv, dx, dy)
        return old + (now - old) * (t / fade)
    }

    func sample(_ share: F3, _ dx: F3, _ dy: F3, world: F4 = .zero, normal: F4 = .zero, light: RasterLight3D? = nil) -> (ink: Float, grain: Float) {
        let point = a.point * share.x + b.point * share.y + c.point * share.z
        let n = a.normal * share.x + b.normal * share.y + c.normal * share.z
        let cell = SIMD2(g.cellFillGrain.x, g.cellFillGrain.y)
        func plane(_ v: F3) -> SIMD2<Float> {
            if a.card != 0 { return SIMD2(v.x, v.y) }
            if abs(n.y) >= abs(n.x), abs(n.y) >= abs(n.z) { return SIMD2(v.x, n.y >= 0 ? v.z : -v.z) / cell }
            if abs(n.x) >= abs(n.z) { return SIMD2(n.x >= 0 ? -v.z : v.z, -v.y) / cell }
            return SIMD2(n.z >= 0 ? v.x : -v.x, -v.y) / cell
        }
        func gradient(_ d: F3) -> SIMD2<Float> {
            plane(a.point * d.x + b.point * d.y + c.point * d.z - point * d.sum())
        }
        var uv = plane(point), hash = a.card
        if hash == 0 {
            let corner = uv.rounded(.down)
            guard let x = Int32(exactly: corner.x), let y = Int32(exactly: corner.y) else { return (0, 1) }
            hash = RasterGlyphs3D.hash(UInt32(bitPattern: x), UInt32(bitPattern: y))
            uv -= corner
        }
        let grain = 1 + (Float(hash >> 24) / 255 - 0.5) * g.cellFillGrain.w
        if a.card == 0, Float((hash >> 16) & 255) / 255 < g.countSparseInk.y { return (0, grain) }
        let x = gradient(dx), y = gradient(dy)
        if g.live.w > 0, a.card == 0, let light { return (liveInk(hash, uv, x, y, world, normal, light), grain) }
        return (atlas.ink(g, hash, uv, x, y), grain)
    }
}
