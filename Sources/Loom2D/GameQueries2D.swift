import Foundation
import LoomSIMD
import LoomGame

extension P2World {
    public func castBox(halfSize: V2, radius: Float = 0, from: V2, translation d: V2, ignore: Int32, category: UInt32, mask: UInt32, oneWay: Bool) -> LoomCastHit? {
        castBox(halfSize: halfSize, radius: radius, from: from, translation: d, ignore: ignore, category: category, mask: mask, oneWay: oneWay, ignoringSeparatingInitialHits: false)
    }

    func castBox(halfSize: V2, radius: Float = 0, from: V2, translation d: V2, ignore: Int32, category: UInt32, mask: UInt32, oneWay: Bool, ignoringSeparatingInitialHits: Bool) -> LoomCastHit? {
        let move = length(d)
        guard p2Valid(from), p2Valid(d), move > 1e-9,
              p2Valid(halfSize), halfSize.x >= 0, halfSize.y >= 0,
              p2Valid(radius), radius >= 0 else { return nil }
        let inflate = halfSize + V2(radius, radius)
        let lo = vmin(from, from + d) - inflate, hi = vmax(from, from + d) + inflate
        queryResults.removeAll()
        let box = P2AABB(lower: lo, upper: hi)
        staticTree.query(box, into: &queryResults)
        dynamicTree.query(box, into: &queryResults)
        var best: LoomCastHit?
        var limit: Float = 1
        var vertices = P2Vertices()
        vertices[0] = -halfSize
        let count: Int
        if halfSize.x == 0 || halfSize.y == 0 {
            vertices[1] = halfSize
            count = halfSize == .zero ? 1 : 2
        } else {
            vertices[1] = V2(halfSize.x, -halfSize.y)
            vertices[2] = halfSize
            vertices[3] = V2(-halfSize.x, halfSize.y)
            count = 4
        }
        let cast = P2ShapeCast(vertices, count: count, radius: radius, from: from, translation: d)
        for k in 0..<queryResults.count {
            let s = queryResults[k]
            let sh = shapes[s]
            guard sh.body != ignore, sh.flags & ShapeFlags.sensor == 0, sh.category & mask != 0, category & sh.mask != 0 else { continue }
            let isOneWay = sh.flags & ShapeFlags.oneWay != 0
            if isOneWay && !oneWay { continue }
            guard var hit = castHit(cast, against: s, limit: limit) else { continue }
            if isOneWay {
                if hit.normal.y > -0.5 { continue }
                if hit.fraction == 0 {
                    let bounds = shapeAABB(s, sims[sh.body].transform)
                    guard d.y > 0, dot(d, hit.normal) < 0, from.y + inflate.y <= bounds.lower.y,
                          from.x + halfSize.x > bounds.lower.x + sh.radius, from.x - halfSize.x < bounds.upper.x - sh.radius else { continue }
                    hit.normal = V2(0, -1)
                }
            }
            if ignoringSeparatingInitialHits && hit.fraction == 0 && dot(d, hit.normal) >= -1e-5 * move { continue }
            limit = hit.fraction
            best = LoomCastHit(fraction: hit.fraction, normal: hit.normal, body: sh.body, velocity: sims[sh.body].type == .static ? .zero : states[sh.body].v, oneWay: isOneWay)
            if limit == 0 { break }
        }
        return best
    }
}

struct P2PlatformerWorld: LoomPlatformerWorld {
    unowned let world: P2World
    let body: Int32
    let category: UInt32
    let mask: UInt32

    func cast(halfSize: SIMD2<Float>, from: SIMD2<Float>, by: SIMD2<Float>, oneWay: Bool) -> LoomCastHit? {
        world.castBox(halfSize: halfSize, from: from, translation: by, ignore: body, category: category, mask: mask, oneWay: oneWay, ignoringSeparatingInitialHits: true)
    }
}
