import Foundation
import LoomSIMD

extension GlyphGPU {
    var isWater: Bool { countSparseInk.w >= 4 }
    var maskOffset: Int { 256 * (Int(countSparseInk.w) & 3) }
}

final class RasterGlyphs3D {
    struct Vertex {
        var point: F3
        let normal: F3
        var card: UInt32 = 0

        func mixed(_ other: Vertex, _ t: Float) -> Vertex {
            Vertex(point: point + (other.point - point) * t, normal: normal + (other.normal - normal) * t, card: card)
        }
    }

    private weak var scene: Scene3DModel?
    private var version = -1
    private var table: [GlyphGPU] = []
    private var masks = [RasterGlyph3D?](repeating: nil, count: 3 * 256)
    private var vertices: [Vertex] = []
    private(set) var time = 0.0
    private(set) var water = RasterWater3D()
    private var phases = ScenePhases3D()
    private(set) var frost: Float = 0, wetness: Float = 0

    var bytes: Int {
        vertices.capacity * MemoryLayout<Vertex>.stride + masks.capacity * MemoryLayout<RasterGlyph3D?>.stride
            + water.bytes + masks.reduce(0) { $0 + ($1?.bytes ?? 0) }
    }

    func begin(_ model: Scene3DModel, _ view: SceneView3D, mask: SceneDriver3D.GlyphProvider) {
        vertices.removeAll(keepingCapacity: true)
        phases = view.phases
        frost = view.frost
        wetness = view.wetness
        time = model.time
        water.update(model)
        guard scene !== model || version != model.glyphTableVersion else { return }
        if scene !== model { masks = Array(repeating: nil, count: masks.count) }
        scene = model
        version = model.glyphTableVersion
        table = model.glyphTable
        let extended = model.glyphCodes.scalars
        func prepare(_ slot: Int) {
            guard masks[slot] == nil else { return }
            let code = slot & 255, index = code - GlyphCodes3D.firstExtended
            let value = extended.indices.contains(index) ? extended[index] : UInt32(code)
            guard code > 32, code < 127 || extended.indices.contains(index), let scalar = Unicode.Scalar(value) else { return }
            masks[slot] = RasterGlyph3D(mask(String(scalar), RasterGlyph3D.width, RasterGlyph3D.height, .surface(weight: slot >> 8)))
        }
        for g in table {
            for i in 0..<Int(g.countSparseInk.x) { prepare(Self.slot(g, i)) }
            if g.isWater {
                prepare(g.maskOffset + RasterWater3D.dash)
                prepare(g.maskOffset + RasterWater3D.doubleDash)
            }
        }
    }

    static func slot(_ g: GlyphGPU, _ index: Int) -> Int {
        let code = (g.codes[index >> 2] >> ((index & 3) * 8)) & 255
        return Int(code) + g.maskOffset
    }

    static func hash(_ x: UInt32, _ y: UInt32) -> UInt32 {
        var h = x &* 0x8da6b343 &+ y &* 0xd8163841
        h = (h ^ (h >> 15)) &* 0x2c1b3c6d
        h = (h ^ (h >> 12)) &* 0x297a2d39
        return h ^ (h >> 15)
    }

    func gust(_ world: F4) -> Double {
        let t = Float(time.truncatingRemainder(dividingBy: ScenePhases3D.clockWrap))
        return phases.gustTurns + Double(phases.gustWave(F3(world.x, world.y, world.z), t))
    }

    func ink(_ g: GlyphGPU, _ hash: UInt32, _ uv: SIMD2<Float>, _ dx: SIMD2<Float>, _ dy: SIMD2<Float>) -> Float {
        let index = Int(((hash & 65535) * UInt32(g.countSparseInk.x)) >> 16)
        return ink(Self.slot(g, index), uv, dx, dy)
    }

    func ink(_ slot: Int, _ uv: SIMD2<Float>, _ dx: SIMD2<Float>, _ dy: SIMD2<Float>) -> Float {
        masks[slot]?.ink(uv, dx, dy) ?? 0
    }

    func append(_ v: Vertex) -> Int {
        vertices.append(v)
        return vertices.count - 1
    }

    func mixed(_ a: Int, _ b: Int, _ t: Float) -> Int {
        append(vertices[a].mixed(vertices[b], t))
    }

    func usesLocalSpace(_ index: Int) -> Bool { table.indices.contains(index) && !table[index].isWater }

    func cutout(_ index: Int) -> Bool { usesLocalSpace(index) && table[index].extra.x > 0 }

    func drivenByLight(_ index: Int) -> Bool { usesLocalSpace(index) && table[index].extra.z > 0 }

    func triangle(_ a: RasterVertex3D, _ b: RasterVertex3D, _ c: RasterVertex3D, _ surface: RasterSurface3D) -> RasterGlyphTriangle3D? {
        guard table.indices.contains(surface.glyph) else { return nil }
        let g = table[surface.glyph]
        guard g.isWater || (a.glyph >= 0 && b.glyph >= 0 && c.glyph >= 0) else { return nil }
        func vertex(_ v: RasterVertex3D) -> Vertex {
            g.isWater ? Vertex(point: v.world, normal: .zero) : vertices[v.glyph]
        }
        return RasterGlyphTriangle3D(atlas: self, g: g, motion: surface.motion, a: vertex(a), b: vertex(b), c: vertex(c))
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

    @inline(never)
    func color(_ marks: (ink: F4, grain: F4), _ light: RasterLight3D, _ surface: RasterSurface3D, base: RasterQuad3D, occlusion: F4,
               world: RasterQuad3D, normal: RasterQuad3D, turned: Bool, seen: SIMDMask<SIMD4<Int32>>) -> RasterQuad3D {
        let stroke = base * marks.grain, fill = g.cellFillGrain.z
        var albedo = stroke * (fill + (g.countSparseInk.z - fill) * marks.ink)
        if atlas.frost > 0 || atlas.wetness > 0 {
            let up = RasterLight3D.share(normal.unit.y * 1.5 - 0.3)
            albedo = albedo + (RasterQuad3D(F4(repeating: 0.92)) - albedo) * (atlas.frost * up * marks.ink)
            albedo = albedo * (1 - 0.28 * atlas.wetness * (0.4 + 0.6 * up))
        }
        let lit = light.color(surface, base: albedo, occlusion: occlusion, world: world, normal: turned ? -normal : normal, seen: seen)
        var result = light.fogged(lit, at: world)
        if atlas.wetness > 0 {
            let n = normal.unit, view = (RasterQuad3D(light.eye) - world).unit
            let reflected = n * (2 * n.dot(view)) - view, facing = reflected.dot(RasterQuad3D(light.towardsSun))
            var spec = F4.zero
            for i in 0..<4 where seen[i] { spec[i] = pow(max(0, facing[i]), 40) }
            let sheen = RasterQuad3D(light.sun) * (spec * 0.3 * atlas.wetness * pointwiseMax(F4.zero, n.y))
            let capped = sheen.lower(result * F4(repeating: 0.3)), room = RasterQuad3D(F4.zero).higher(RasterQuad3D(F4(repeating: 1)) - result)
            let sum = (room + capped).higher(RasterQuad3D(F4(repeating: 1e-3)))
            result = result + RasterQuad3D(capped.x * room.x / sum.x, capped.y * room.y / sum.y, capped.z * room.z / sum.z)
        }
        if g.extra.y > 0 {
            let glow = result.higher(light.distanceFogged(stroke * F4(repeating: g.extra.y), at: world) * marks.ink), inked = marks.ink .> 0
            result = RasterQuad3D(result.x.replacing(with: glow.x, where: inked), result.y.replacing(with: glow.y, where: inked),
                                  result.z.replacing(with: glow.z, where: inked))
        }
        return result
    }

    static func pick(_ hash: UInt32, _ slot: UInt32) -> UInt32 {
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

    @inline(never)
    func sample(_ shares: RasterQuad3D, _ t: RasterTriangle3D, _ sum: F4, world: RasterQuad3D, normal: RasterQuad3D, light: RasterLight3D,
                seen: SIMDMask<SIMD4<Int32>>) -> (ink: F4, grain: F4) {
        var marks = (ink: F4.zero, grain: F4.zero)
        for i in 0..<4 where seen[i] {
            let inverse: Float = sum[i] > 0 ? 1 / sum[i] : 0
            (marks.ink[i], marks.grain[i]) = sample(shares[i], t.weightX * inverse, t.weightY * inverse, world: F4(world[i], 0), normal: F4(normal[i], 0), light: light)
        }
        return marks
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
