import XCTest
@testable import Loom3DPhysics

final class TriangleRayTests: XCTestCase {
    private func world(_ geometry: P3Geometry) -> P3World {
        let world = P3World(P3WorldDef())
        let body = world.createBody(P3BodyDef(type: .static))
        XCTAssertGreaterThanOrEqual(world.addShape(body, geometry), 0)
        return world
    }

    func testSharedDiagonalFromBothSidesAcrossDominantAxes() throws {
        let vertices = [V3.zero, V3(1, 0, 0), V3(0, 0, 1), V3(1, 0, 1)]
        for indices: [Int32] in [[0, 2, 1, 1, 2, 3], [3, 2, 1, 1, 2, 0]] {
            let w = world(.mesh(vertices: vertices, indices: indices))
            for i in 0...32 {
                let x = Float(i) / 32
                let target = V3(x, 0, 1 - x)
                for delta in [V3(8191, 257, -313), V3(-433, 8191, 73), V3(173, -137, 8191)] {
                    for d in [delta, -delta] {
                        let hit = try XCTUnwrap(w.rayCastClosest(from: target - d, to: target + d), "\(target), \(d)")
                        XCTAssertEqual(hit.fraction, 0.5)
                        XCTAssertEqual(hit.point, target)
                        XCTAssertEqual(hit.normal, V3(0, d.y > 0 ? -1 : 1, 0))
                    }
                }
            }
        }
    }

    func testNoToleranceBandOutsideTriangle() throws {
        let w = world(.mesh(vertices: [.zero, V3(1, 0, 0), V3(0, 0, 1)], indices: [0, 1, 2]))
        func cast(_ x: Float) -> P3RayHit? {
            w.rayCastClosest(from: V3(x, 1, 0.5), to: V3(x, -1, 0.5))
        }
        XCTAssertNil(cast(Float(0.5).nextUp))
        XCTAssertNotNil(cast(0.5))
        XCTAssertNotNil(cast(Float(0.5).nextDown))
    }

    func testShortRaysAndHalfOpenSegment() throws {
        let w = world(.mesh(vertices: [.zero, V3(0.001, 0, 0), V3(0, 0, 0.001)], indices: [0, 1, 2]))
        let p = V3(0.00025, 0, 0.00025), d = V3(0, 1e-8, 0)
        XCTAssertEqual(w.rayCastClosest(from: p + d, to: p - d)?.fraction, 0.5)
        XCTAssertEqual(w.rayCastClosest(from: p, to: p - d)?.fraction, 0)
        XCTAssertNil(w.rayCastClosest(from: p + d, to: p))
        XCTAssertNil(w.rayCastClosest(from: p, to: p))
        XCTAssertNil(w.rayCastClosest(from: p, to: .zero))
    }

    func testHeightfieldBoundaryUsesStoredVertexCoordinates() throws {
        for width: Float in [0.1, -0.1] {
            let w = world(.heightfield(heights: Array(repeating: 0, count: 28), rows: 2, columns: 14, cellSize: V3(width, 1, 1)))
            let x = 13 * width
            func cast(_ x: Float) -> P3RayHit? {
                w.rayCastClosest(from: V3(x, 2, 0.25), to: V3(x, -2, 0.25))
            }
            XCTAssertEqual(cast(x)?.point, V3(x, 0, 0.25))
            XCTAssertNil(cast(width > 0 ? x.nextUp : x.nextDown))
            XCTAssertNotNil(cast(width > 0 ? x.nextDown : x.nextUp))
        }
    }
}
