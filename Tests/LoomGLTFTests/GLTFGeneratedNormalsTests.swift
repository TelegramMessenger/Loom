import Loom3D
import LoomGLTF
import XCTest

final class GLTFGeneratedNormalsTests: XCTestCase {
    private func normals(_ positions: [Float], triangles: [UInt16], supplied: [Float]? = nil) throws -> [SIMD3<Float>] {
        var writer = GLTFWriter()
        var attributes = ["POSITION": writer.floats(positions, type: "VEC3", minMax: true)]
        if let supplied { attributes["NORMAL"] = writer.floats(supplied, type: "VEC3") }
        let indices = writer.uint16(triangles, type: "SCALAR")
        writer.meshes = [["primitives": [["attributes": attributes, "indices": indices]]]]
        writer.nodes = [["mesh": 0]]
        writer.sceneNodes = [0]
        let payload = try GLTFImporter.payload(from: writer.glb())
        let asset = try Model3DAsset(id: "triangle", payload: payload)
        return try XCTUnwrap(asset.submeshes.first).vertices.map { SIMD3($0.nx, $0.ny, $0.nz) }
    }

    func testWindingAndOrientationDoNotChangeWithTriangleSize() throws {
        for edge: Float in [1e-12, 1e-30, 1e8] {
            let positions: [Float] = [0, 0, 0, 0, edge, 0, 0, 0, edge]
            for (indices, x): ([UInt16], Float) in [([0, 1, 2], 1), ([0, 2, 1], -1)] {
                XCTAssertEqual(try normals(positions, triangles: indices), [SIMD3<Float>](repeating: SIMD3(x, 0, 0), count: 3), "\(edge)")
            }
        }
    }

    func testRareTinyFacesDoNotChangeOrdinaryFacesInTheSameMesh() throws {
        let e: Float = 1e-30
        let p: [Float] = [0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, e, 0, 0, 0, e]
        XCTAssertEqual(try normals(p, triangles: [0, 1, 2, 3, 4, 5]), [
            SIMD3(0, 0, 1), SIMD3(0, 0, 1), SIMD3(0, 0, 1), SIMD3(1, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 0, 0)
        ])
    }

    func testNearlyCancelledTinyFacesKeepTheRelativeCancellationFallback() throws {
        let e: Float = 1e-12
        let p: [Float] = [0, 0, 0, 0, e, 0, 0, 0, e, 0, 0, e.nextUp]
        let found = try normals(p, triangles: [0, 1, 2, 0, 3, 1])
        XCTAssertEqual(found[0], SIMD3(0, 1, 0))
        XCTAssertEqual(found[1], SIMD3(0, 1, 0))
        XCTAssertEqual(found[2], SIMD3(1, 0, 0))
        XCTAssertEqual(found[3], SIMD3(-1, 0, 0))
    }

    func testSharedNormalsRemainAreaWeightedAndUnusedVerticesKeepTheirFallback() throws {
        let e: Float = 0.0005
        let p: [Float] = [0, 0, 0, 0, e, 0, 0, 0, e, 2 * e, 0, 0, 3 * e, 0, 0]
        let found = try normals(p, triangles: [0, 1, 2, 0, 2, 3, 0, 0, 0])
        for i in [0, 2] {
            XCTAssertEqual(found[i].x, 1 / Float(5).squareRoot(), accuracy: 1e-6)
            XCTAssertEqual(found[i].y, 2 / Float(5).squareRoot(), accuracy: 1e-6)
            XCTAssertEqual(found[i].z, 0)
        }
        XCTAssertEqual(found[1], SIMD3(1, 0, 0))
        XCTAssertEqual(found[4], SIMD3(0, 1, 0))
        let flat: [Float] = [0, 0, 0, e, 0, 0, 2 * e, 0, 0]
        XCTAssertEqual(try normals(flat, triangles: [0, 1, 2]), [SIMD3<Float>](repeating: SIMD3(0, 1, 0), count: 3))
    }

    func testSuppliedNormalsAreNotRegenerated() throws {
        let e: Float = 0.0005
        let p: [Float] = [0, 0, 0, 0, e, 0, 0, 0, e]
        let supplied: [Float] = [0, 0, -1, 0, 0, -1, 0, 0, -1]
        XCTAssertEqual(try normals(p, triangles: [0, 1, 2], supplied: supplied), [SIMD3<Float>](repeating: SIMD3(0, 0, -1), count: 3))
    }
}
