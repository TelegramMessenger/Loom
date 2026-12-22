import LoomGame
import XCTest

final class NavMeshTranslatedPolygonTests: XCTestCase {
    func testSmallWalkableTriangleSurvivesTranslationAndWinding() {
        for coordinate: Float in [0, 4_000_000] {
            let offset = SIMD3<Float>(coordinate, 0, coordinate)
            let triangle = [SIMD3<Float>(0, 0, 0), SIMD3<Float>(0, 0, 1), SIMD3<Float>(1, 0, 4)].map { $0 + offset }
            let start = SIMD3<Float>(0.25, 0, 1.25) + offset
            let end = SIMD3<Float>(0.5, 0, 2.25) + offset
            for polygon in [triangle, Array(triangle.reversed())] {
                let mesh = LoomNavMesh(polygons: [polygon], weld: 0)
                XCTAssertEqual(mesh.polygonCount, 1, "offset \(coordinate)")
                XCTAssertEqual(mesh.polygon(at: start), 0)
                var path: [SIMD3<Float>] = []
                XCTAssertTrue(mesh.findPath(from: start, to: end, into: &path), "offset \(coordinate)")
                XCTAssertEqual(path, [start, end])
            }
        }
    }
}
