import XCTest
import LoomSIMD
@testable import Loom3DPhysics

final class HullBuildTests: XCTestCase {
    private var random = P3Scenes.Random(0xB01D)

    private struct Reference {
        var verts: [V3], faces: [[Int32]]

        init?(_ input: [V3]) {
            var pts: [V3] = []
            for p in input where !pts.contains(where: { lenSq3($0 - p) < 1e-8 }) { pts.append(p) }
            guard pts.count >= 4 else { return nil }
            let lo = pts.reduce(pts[0], vmin3), hi = pts.reduce(pts[0], vmax3), scale = max(len3(hi - lo), 1e-3), eps = 1e-4 * scale
            var sides: [(normal: V3, offset: Float, on: [Int])] = []
            for i in pts.indices {
                for j in pts.indices.dropFirst(i + 1) {
                    for k in pts.indices.dropFirst(j + 1) {
                        var normal = cross3(pts[j] - pts[i], pts[k] - pts[i])
                        let l = len3(normal)
                        if l < 1e-6 * scale * scale { continue }
                        normal /= l
                        var d = dot3(normal, pts[i])
                        let above = pts.contains { dot3(normal, $0) - d > eps }, below = pts.contains { dot3(normal, $0) - d < -eps }
                        if above && below { continue }
                        if above { normal = -normal; d = -d }
                        if sides.contains(where: { dot3($0.normal, normal) > 1 - 1e-5 && abs($0.offset - d) < eps }) { continue }
                        sides.append((normal, d, pts.indices.filter { abs(dot3(normal, pts[$0]) - d) <= eps }))
                    }
                }
            }
            guard sides.count >= 4, sides.allSatisfy({ $0.on.count > 2 }) else { return nil }
            let loops = sides.map { side -> [Int] in
                let c = side.on.reduce(V3.zero) { $0 + pts[$1] } / Float(side.on.count), (t1, t2) = tangentBasis(side.normal)
                let angles = side.on.map { m in (atan2(dot3(pts[m] - c, t2), dot3(pts[m] - c, t1)), m) }
                var loop = angles.sorted { $0.0 < $1.0 }.map(\.1)
                while loop.count > 3, let i = loop.indices.first(where: { i in
                    let a = pts[loop[(i + loop.count - 1) % loop.count]], b = pts[loop[i]], c = pts[loop[(i + 1) % loop.count]]
                    return dot3(cross3(b - a, c - b), side.normal) < 1e-6 * scale * scale
                }) { loop.remove(at: i) }
                return loop
            }
            let kept = Set(loops.joined())
            var order: [Int] = []
            for side in sides { for m in side.on where kept.contains(m) && !order.contains(m) { order.append(m) } }
            verts = order.map { pts[$0] }
            faces = loops.map { $0.map { Int32(order.firstIndex(of: $0)!) } }
        }
    }

    private func solid(_ points: [V3], _ faces: [[Int32]]) -> (volume: Float, center: V3) {
        var volume: Float = 0, center = V3.zero
        for face in faces {
            for i in 1..<(face.count - 1) {
                let a = points[Int(face[0])], b = points[Int(face[i])], c = points[Int(face[i + 1])], part = dot3(a, cross3(b, c)) / 6
                volume += part
                center += (a + b + c) / 4 * part
            }
        }
        return (volume, center / volume)
    }

    private func inertia(_ points: [V3], _ faces: [[Int32]], _ center: V3) -> [Double] {
        var sums = [Double](repeating: 0, count: 6)
        for face in faces {
            for i in 1..<(face.count - 1) {
                let corners = [face[0], face[i], face[i + 1]].map { points[Int($0)] - center }, sum = corners[0] + corners[1] + corners[2]
                let volume = Double(dot3(corners[0], cross3(corners[1], corners[2]))) / 6
                for (slot, (a, b)) in [(0, 0), (1, 1), (2, 2), (0, 1), (1, 2), (2, 0)].enumerated() {
                    let products = corners.reduce(Double(sum[a]) * Double(sum[b])) { $0 + Double($1[a]) * Double($1[b]) }
                    sums[slot] += volume / 20 * products
                }
            }
        }
        return [sums[1] + sums[2], sums[0] + sums[2], sums[0] + sums[1], -sums[3], -sums[4], -sums[5]]
    }

    private func vector(_ scale: Float = 1) -> V3 {
        V3(random.range(-scale, scale), random.range(-scale, scale), random.range(-scale, scale))
    }

    private func unit() -> V3 { norm3(vector() + V3(0, 0.001, 0)) }

    private func ring(_ count: Int, _ y: Float, _ radius: Float = 1) -> [V3] {
        (0..<count).map { i -> V3 in
            let angle = Float(i) / Float(count) * 2 * .pi
            return V3(cos(angle) * radius, y, sin(angle) * radius)
        }
    }

    private func grid(_ x: Int, _ y: Int, _ z: Int) -> [V3] {
        (0..<x * y * z).map { V3(Float($0 % x), Float($0 / x % y), Float($0 / x / y)) }
    }

    func testABoxRestsOnEveryQuarterOfABlockWithARaisedCorner() {
        for raised: Float in [0, 0.0005, 0.001, 0.002, 0.004] {
            for (x, z) in [(0.25, 0.25), (-0.25, -0.25), (0.25, -0.25), (-0.25, 0.25)] as [(Float, Float)] {
                let world = P3World()
                var block = grid(2, 2, 2).map { $0 - V3(repeating: 0.5) }
                block[7].y += raised
                world.addShape(world.createBody(P3BodyDef(type: .static)), .hull(points: block))
                let box = world.createBody(P3BodyDef(type: .dynamic, position: V3(x, 0.8, z)))
                world.addShape(box, .box(halfExtents: V3(repeating: 0.05)))
                for _ in 0..<120 { world.step(1 / 60) }
                XCTAssertEqual(world.position(box).y, 0.55, accuracy: 0.005, "corner higher by \(raised), box at \(x), \(z)")
            }
        }
    }

    func testMassAndInertiaMatchTheSumOverTetrahedra() throws {
        let world = P3World(P3WorldDef())
        for points in [ring(12, -0.4) + ring(7, 0.6, 0.5), (0..<20).map { _ in unit() * V3(1, 0.3, 2) }, grid(3, 2, 4).map { $0 * V3(0.5, 1, 0.3) + V3(2, 0, -1) }] {
            let expected = try XCTUnwrap(Reference(points)), (volume, middle) = solid(expected.verts, expected.faces)
            let tensor = inertia(expected.verts, expected.faces, middle).map { Float($0) }, size = 2 * (tensor[0] + tensor[1] + tensor[2])
            let shape = world.addShape(world.createBody(P3BodyDef(type: .dynamic)), .hull(points: points)), found = world.shapeMass(shape), density = world.shapes[shape].density
            XCTAssertEqual(found.mass, volume * density, accuracy: 1e-4 * volume * density)
            XCTAssertEqual(len3(found.center - middle), 0, accuracy: 1e-4)
            for (value, (a, b)) in zip(tensor, [(0, 0), (1, 1), (2, 2), (0, 1), (1, 2), (2, 0)]) {
                XCTAssertEqual(found.inertia[a][b], value * density, accuracy: 1e-4 * size * density)
            }
        }
    }
}
