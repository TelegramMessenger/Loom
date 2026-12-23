import XCTest
import Loom3D
import LoomGLTF
import LoomModelPayload
import LoomSIMD

final class GLTFFlattenedNormalsTests: XCTestCase {
    private func triangle(_ nodes: [[String: Any]]) -> GLTFWriter {
        var w = GLTFWriter()
        let p = w.floats([0, 0, 0, 1, 0, 0, 0, 1, 0], type: "VEC3", minMax: true)
        let n = w.floats([0, 0, 1, 0, 0, 1, 0, 0, 1], type: "VEC3")
        w.meshes = [["primitives": [["attributes": ["POSITION": p, "NORMAL": n]]]]]
        w.nodes = nodes
        w.sceneNodes = [0]
        return w
    }

    private func check(_ mesh: ModelPreviewPayload.Mesh, indices: [UInt32], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(mesh.indices, indices, file: file, line: line)
        func vector(_ values: [Float], at i: Int) -> SIMD3<Double> {
            SIMD3(Double(values[i]), Double(values[i + 1]), Double(values[i + 2]))
        }
        let p = mesh.indices.map { vector(mesh.positions, at: 3 * Int($0)) }
        let face = simd_normalize(simd_cross(p[1] - p[0], p[2] - p[0]))
        for i in [0, 3, 6] {
            let normal = vector(mesh.normals, at: i)
            XCTAssertEqual(simd_length(normal - face), 0, accuracy: 1e-5, file: file, line: line)
        }
    }

    func testTinyMirroredAndFlatScalesPreserveTheCorrectWinding() throws {
        for (scale, indices): ([Float], [UInt32]) in [
            ([-1e-16, 1e-16, 1e-16], [0, 2, 1]), ([1e-16, 1e-16, 0], [0, 1, 2]),
        ] {
            let mesh = try XCTUnwrap(GLTFImporter.payload(from: triangle([["mesh": 0, "scale": scale]]).glb()).meshes.first)
            check(mesh, indices: indices)
        }
    }
}
