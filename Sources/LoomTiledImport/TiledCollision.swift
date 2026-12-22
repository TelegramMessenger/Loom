import LoomGame

enum TiledCollision {
    typealias Point = SIMD2<Double>
    static let maxCorners = 2 + LoomTiled.maxTileShapes * (LoomTiled.maxShapeVertices - 2)

    static func polygons(_ points: [Point], transform: (Point) -> Point) throws -> [LoomTilePolygon] {
        var ring = simplified(points)
        guard ring.count >= 3 else { return [] }
        guard ring.count <= maxCorners else {
            throw LoomTilemapError("collision polygon has more than \(maxCorners) corners; simplify it")
        }
        try validate(ring)
        let area = ring.indices.reduce(0.0) { $0 + cross(.zero, ring[$1], ring[($1 + 1) % ring.count]) }
        if area < 0 { ring.reverse() }
        var pieces = [[Point]]()
        while !convex(ring) {
            guard let index = ring.indices.first(where: { ear(ring, $0) }) else {
                throw LoomTilemapError("cannot decompose collision polygon")
            }
            pieces.append([ring[(index + ring.count - 1) % ring.count], ring[index], ring[(index + 1) % ring.count]])
            ring.remove(at: index)
            ring = simplified(ring)
        }
        pieces.append(ring)
        var result = [LoomTilePolygon]()
        while var piece = pieces.popLast() {
            var index = 0
            while index < pieces.count {
                if let joined = merged(piece, pieces[index]) {
                    piece = joined
                    pieces.remove(at: index)
                    index = 0
                } else {
                    index += 1
                }
            }
            let clipped = simplified(clip(piece.map(transform)).map { Point(SIMD2<Float>($0)) })
            guard clipped.count >= 3 else { continue }
            guard convex(clipped) else { throw LoomTilemapError("collision polygon loses precision at tile scale") }
            var start = 1
            while start < clipped.count - 1 {
                let end = min(start + LoomTiled.maxShapeVertices - 2, clipped.count - 1)
                let vertices = [clipped[0]] + clipped[start...end]
                result.append(LoomTilePolygon(vertices.map { SIMD2<Float>($0) }))
                start = end
            }
        }
        return result
    }

    private static func cross(_ a: Point, _ b: Point, _ c: Point) -> Double {
        (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
    }

    private static func simplified(_ points: [Point]) -> [Point] {
        var ring = [Point]()
        for p in points where ring.last != p { ring.append(p) }
        if ring.count > 1, ring.first == ring.last { ring.removeLast() }
        var i = 0
        while ring.count >= 3 && i < ring.count {
            let a = ring[(i + ring.count - 1) % ring.count], b = ring[i], c = ring[(i + 1) % ring.count]
            if cross(a, b, c) == 0 && between(a, b, c) {
                ring.remove(at: i)
                i = max(0, i - 1)
            } else {
                i += 1
            }
        }
        return ring
    }

    private static func between(_ a: Point, _ b: Point, _ c: Point) -> Bool {
        min(a.x, c.x) <= b.x && b.x <= max(a.x, c.x) && min(a.y, c.y) <= b.y && b.y <= max(a.y, c.y)
    }

    private static func validate(_ ring: [Point]) throws {
        for i in ring.indices {
            let a = ring[i], b = ring[(i + 1) % ring.count]
            for j in ring.indices where j != i && j != (i + 1) % ring.count {
                let c = ring[j], d = ring[(j + 1) % ring.count]
                let touches = cross(a, b, c) == 0 && between(a, c, b)
                let crosses = j > i && cross(a, b, c) * cross(a, b, d) < 0 && cross(c, d, a) * cross(c, d, b) < 0
                if touches || crosses {
                    throw LoomTilemapError("collision polygon intersects itself")
                }
            }
        }
    }

    private static func convex(_ ring: [Point]) -> Bool {
        ring.indices.allSatisfy { cross(ring[$0], ring[($0 + 1) % ring.count], ring[($0 + 2) % ring.count]) > 0 }
    }

    private static func ear(_ ring: [Point], _ i: Int) -> Bool {
        let a = ring[(i + ring.count - 1) % ring.count], b = ring[i], c = ring[(i + 1) % ring.count]
        guard cross(a, b, c) > 0 else { return false }
        for p in ring where p != a && p != b && p != c {
            if cross(a, b, p) >= 0 && cross(b, c, p) >= 0 && cross(c, a, p) >= 0 { return false }
        }
        return true
    }

    private static func merged(_ a: [Point], _ b: [Point]) -> [Point]? {
        for i in a.indices {
            guard let j = b.firstIndex(of: a[(i + 1) % a.count]), b[(j + 1) % b.count] == a[i] else { continue }
            let left = (1..<a.count).map { a[(i + $0) % a.count] }
            let right = (1..<b.count).map { b[(j + $0) % b.count] }
            let joined = simplified(left + right)
            if convex(joined) { return joined }
        }
        return nil
    }

    private static func clip(_ points: [Point]) -> [Point] {
        var result = points
        for axis in 0...1 {
            for boundary in [0.0, 1.0] {
                guard var previous = result.last else { return [] }
                let input = result
                result = []
                for current in input {
                    let inside = boundary == 0 ? current[axis] >= 0 : current[axis] <= 1
                    let wasInside = boundary == 0 ? previous[axis] >= 0 : previous[axis] <= 1
                    if inside != wasInside {
                        let t = (boundary - previous[axis]) / (current[axis] - previous[axis])
                        var cut = previous + (current - previous) * t
                        cut[axis] = boundary
                        result.append(cut)
                    }
                    if inside { result.append(current) }
                    previous = current
                }
            }
        }
        return result
    }
}
