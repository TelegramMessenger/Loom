import Foundation
import LoomSIMD

struct RasterWater3D {
    static let dash = Int(UInt8(ascii: "-")), doubleDash = Int(UInt8(ascii: "="))
    private static let cycle = Float(2 * Double.pi / ScenePhases3D.clockWrap)
    private var time: Float = 0
    private(set) var drift = SIMD2<Float>.zero
    private var ripples: [SIMD2<Float>] = []
    private var rain: Float = 0

    var bytes: Int { ripples.capacity * MemoryLayout<SIMD2<Float>>.stride }

    mutating func update(_ scene: Scene3DModel) {
        ripples.removeAll(keepingCapacity: true)
        rain = 0
        guard scene.hasWater else { return }
        time = Float(scene.time.truncatingRemainder(dividingBy: ScenePhases3D.clockWrap))
        drift.x = Float(scene.time * 0.12)
        for id in scene.rippleIds {
            guard let n = scene.node(id), n.shown else { continue }
            let p = n.worldPosition
            ripples.append(SIMD2(p.x, p.z))
        }
        for n in scene.particleNodes where n.shown { rain = max(rain, n.particles?.rings ?? 0) }
    }

    private static func length(_ d: SIMD2<Float>) -> Float {
        (d.x * d.x + d.y * d.y).squareRoot()
    }

    private func drop(_ p: SIMD2<Float>) -> Float {
        let cell = (p / 0.7).rounded(.down)
        guard let x = Int32(exactly: cell.x), let y = Int32(exactly: cell.y) else { return 0 }
        let h = RasterGlyphs3D.hash(UInt32(bitPattern: x) &+ 9001, UInt32(bitPattern: y) &+ 77)
        guard Float((h >> 8) & 255) / 255 < rain else { return 0 }
        let phase = time * (5325 / Float(ScenePhases3D.clockWrap)) + Float(h & 65535) / 65535
        let life = phase - floor(phase)
        let offset = SIMD2(Float((h >> 16) & 255), Float(h >> 24)) / 510
        let gap = abs(Self.length(p - (cell + 0.25 + offset) * 0.7) - life * 0.3)
        return max(0, 1 - gap / 0.025) * (1 - life)
    }

    func waves(_ p: SIMD2<Float>, _ ink: Float, _ shadow: Float) -> Float {
        let phase = time * Self.cycle
        let wave = sin(p.y * 14 + sin(p.x * 3 + phase * 652) * 1.2 + phase * 717)
        let glint = pow(max(0, wave), 28) * 0.5 * shadow
        let marks: Float = sin(p.y * 3 + p.x * 0.9 + phase * 196) >= 0.65 ? 0.25 * ink : 0
        var rings: Float = 0
        for ripple in ripples {
            let distance = Self.length(p - ripple)
            let crest = sin(distance * 20 - phase * 2282)
            if crest > 0 { rings += pow(crest, 22) * exp(-distance * 0.65) }
        }
        if rain > 0 { rings += drop(p) }
        return marks + glint + min(1, rings) * 0.9
    }

    private static func streak(_ r: F4, _ l: F4, _ jitter: Float) -> Float {
        let rr = r.x * r.x + r.z * r.z, ll = l.x * l.x + l.z * l.z
        guard rr > 1e-6, ll > 1e-6 else { return 0 }
        let lateral = 1 - (r.x * l.x + r.z * l.z) / (rr * ll).squareRoot()
        let vertical = r.y - l.y + jitter
        return exp(-lateral / 0.0012 - vertical * vertical / 0.05)
    }

    static func reflection(_ centre: F4, _ hash: UInt32, _ light: RasterLight3D, _ shadow: Float) -> F4 {
        let v = RasterLight3D.unit(light.eye - centre)
        let r = F4(-v.x, v.y, -v.z, 0), jitter = (Float(hash >> 24) / 255 - 0.5) * 0.06
        var glow = light.sun * (streak(r, light.towardsSun, jitter) * shadow)
        for point in light.points {
            let d = point.position - centre
            let distance = RasterLight3D.dot(d, d).squareRoot()
            let falloff = 1 - distance / (point.range * 2.5)
            if falloff > 0 { glow += point.color * (streak(r, d / max(distance, 1e-4), jitter) * falloff) }
        }
        return glow
    }
}

extension RasterGlyphTriangle3D {
    @inline(never)
    func water(_ base: RasterQuad3D, _ t: RasterTriangle3D, _ sum: F4, world: RasterQuad3D, light: RasterLight3D,
               seen: SIMDMask<SIMD4<Int32>>) -> RasterQuad3D {
        let size = SIMD2(g.cellFillGrain.x, g.cellFillGrain.y), drift = atlas.water.drift
        var colors = RasterQuad3D(.zero), tints = colors, uv = RasterPoint3D(.zero, .zero), glows = F4.zero, shadows = glows, keeps = glows
        var hashes = SIMD4<UInt32>.zero, streaks = SIMD4<Int32>.zero, marked = SIMDMask<SIMD4<Int32>>(repeating: false), bright = marked
        for i in 0..<4 where seen[i] {
            let place = world[i], at = F4(place, 0), own = F4(base[i], 0)
            let shadow = light.shadow?.visibility(place, F3(0, 1, 0)) ?? 1
            let keep = light.shadows.ambient + (1 - light.shadows.ambient) * shadow
            let view = RasterLight3D.unit(light.eye - at)
            let fresnel = pow(1 - max(0, min(1, view.y)), 4)
            var color = (own * (light.ambient * 0.5 + 0.08) + light.fogColor * (fresnel * 0.3)) * keep
            let cloud = light.clouds?.sunlight(at: at) ?? 1
            color *= 1 - 0.3 * (1 - cloud)
            colors[i] = F3(color.x, color.y, color.z)
            let grid = (SIMD2(place.x, place.z) + drift) / size, cell = grid.rounded(.down)
            guard let x = Int32(exactly: cell.x), let y = Int32(exactly: cell.y) else { continue }
            let hash = RasterGlyphs3D.hash(UInt32(bitPattern: x), UInt32(bitPattern: y))
            let centre = (cell + 0.5) * size - drift
            let glow = RasterWater3D.reflection(F4(centre.x, place.y, centre.y, 0), hash, light, shadow * cloud)
            let level = max(glow.x, glow.y, glow.z)
            marked[i] = true
            (uv.x[i], uv.y[i]) = (grid.x - cell.x, grid.y - cell.y)
            (glows[i], shadows[i], keeps[i]) = (level, shadow, keep)
            var tint = glow
            if level > 0.18 {
                bright[i] = true
                streaks[i] = atlas.start(g.maskOffset + (level > 0.55 ? RasterWater3D.doubleDash : RasterWater3D.dash))
            } else {
                hashes[i] = hash
                if g.live.w > 0 {
                    var phase = atlas.time * Double(g.live.x) + Double((hash >> 8) & 255) / 255
                    if g.live.z > 0 { phase += atlas.gust(at) * Double(g.live.z) }
                    if let slot = Int64(exactly: floor(phase)) { hashes[i] = Self.pick(hash, UInt32(truncatingIfNeeded: slot)) }
                }
                tint = own * 0.65 + 0.35 + light.sun * 0.15
            }
            tints[i] = F3(tint.x, tint.y, tint.z)
        }
        let inverse = F4.zero.replacing(with: 1 / sum, where: sum .> 0)
        func gradient(_ weight: F3) -> RasterPoint3D {
            let d = RasterQuad3D(F4(weight, 0)) * inverse, v = RasterQuad3D(a.point, b.point, c.point, shares: d) - world * (d.x + d.y + d.z)
            return RasterPoint3D(v.x / size.x, v.z / size.y)
        }
        let letters = atlas.picked(material, UInt32(g.countSparseInk.x), hashes).replacing(with: streaks, where: bright)
        let ink = RasterGlyph3D.ink(atlas.texels, letters, uv, gradient(t.weightX), gradient(t.weightY), seen: marked)
        for i in 0..<4 where ink[i] > 0 {
            var strength = ink[i]
            if bright[i] {
                strength = strength * (glows[i] > 0.55 ? 1.4 : 0.8) / glows[i]
            } else {
                strength = strength * atlas.water.waves(SIMD2(world.x[i], world.z[i]), g.countSparseInk.z, shadows[i]) * keeps[i]
            }
            colors[i] += tints[i] * strength
        }
        return light.distanceFogged(colors, at: world)
    }
}
