import XCTest
import Loom3D
import LoomGLTF
import LoomModelPayload

final class GLTFTextureTransformTests: XCTestCase {
    private let ext = "KHR_texture_transform"

    private func material(set: Any? = nil, transform: Any? = nil) -> [String: Any] {
        var info: [String: Any] = ["index": 0]
        info["texCoord"] = set
        if let transform { info["extensions"] = [ext: transform] }
        return ["pbrMetallicRoughness": ["baseColorTexture": info]]
    }

    private func triangle() -> GLTFWriter {
        var w = GLTFWriter()
        let position = w.floats([0, 0, 0, 1, 0, 0, 0, 1, 0], type: "VEC3", minMax: true)
        let uv = w.floats([0, 0, 1, 0, 0, 1], type: "VEC2")
        let second = w.uint16([65535, 0, 0, 65535, 65535, 65535], type: "VEC2")
        w.accessors[second]["normalized"] = true
        let attributes = ["POSITION": position, "TEXCOORD_0": uv, "TEXCOORD_1": second]
        w.meshes = [["primitives": [["attributes": attributes, "material": 0]]]]
        w.nodes = [["mesh": 0]]
        w.sceneNodes = [0]
        w.extensionsUsed = [ext]
        w.textures = [["source": 0]]
        w.images = [["uri": "atlas.png"]]
        return w
    }

    func testRequiredOverrideScalesRotatesAndOffsetsBeforeFlippingV() throws {
        var w = triangle()
        let transform: [String: Any] = ["texCoord": 1, "scale": [2, -3], "rotation": Double.pi / 2, "offset": [0.25, 0.5]]
        w.materials = [material(set: 0, transform: transform)]
        var root = w.document(bufferURI: "data:application/octet-stream;base64," + w.bin.base64EncodedString())
        root["extensionsRequired"] = [ext]
        let data = try JSONSerialization.data(withJSONObject: root)
        var options = GLTFImportOptions.untrusted
        options.maxReadComponents = 15
        let encoded = try GLTFImporter.encodedPayload(from: data, options: options)
        let payload = try ModelPreviewPayload.decode(encoded, limits: .untrusted)
        let uv = try XCTUnwrap(payload.meshes.first).texcoords
        let expected: [Float] = [0.25, -1.5, 3.25, 0.5, 3.25, -1.5]
        XCTAssertEqual(uv.count, expected.count)
        for (value, target) in zip(uv, expected) { XCTAssertEqual(value, target, accuracy: 1e-6) }
        options.maxReadComponents -= 1
        XCTAssertThrowsError(try GLTFImporter.payload(from: data, options: options)) {
            guard case GLTFError.limitExceeded = $0 else { return XCTFail("unexpected \($0)") }
        }
    }

    func testSharedImageAndAccessorKeepIndependentMaterialMappings() throws {
        var w = triangle()
        w.materials = [material(set: 1, transform: ["offset": [-1, 2]]), material(set: 1),
                       material(set: 1, transform: ["texCoord": 0, "scale": [0, 2]]), material(transform: [:]), material()]
        let attributes = ["POSITION": 0, "TEXCOORD_0": 1, "TEXCOORD_1": 2]
        w.meshes[0]["primitives"] = w.materials.indices.map { ["attributes": attributes, "material": $0] as [String: Any] }
        var options = GLTFImportOptions.plugin
        let atlas = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAYAAAD0In+KAAAADklEQVR4nGP4z8AAQv8BD/kD/YURmXYAAAAASUVORK5CYII="))
        var requests: [String] = []
        options.resolveURI = { requests.append($0); return atlas }
        options.maxReadComponents = 21
        options.limits.maxVertices = 15
        let payload = try GLTFImporter.payload(from: w.glb(), options: options)
        XCTAssertEqual(requests, ["atlas.png"])
        #if canImport(ImageIO)
        XCTAssertEqual(payload.textures.count, 1)
        XCTAssertEqual(payload.materials.map(\.texture), [0, 0, 0, 0, 0])
        #endif
        XCTAssertEqual(payload.meshes.map(\.material), [0, 1, 2, 3, 4])
        XCTAssertEqual(payload.meshes.map(\.texcoords), [
            [0, -1, -1, -2, 0, -2], [1, 1, 0, 0, 1, 0], [0, 1, 0, 1, 0, -1],
            [0, 1, 1, 1, 0, 0], [0, 1, 1, 1, 0, 0],
        ])
        options.limits.maxVertices -= 1
        XCTAssertThrowsError(try GLTFImporter.payload(from: w.glb(), options: options)) {
            guard case GLTFError.limitExceeded = $0 else { return XCTFail("unexpected \($0)") }
        }
    }

    func testSparseOverlayOnStridedSetChargesSparseIndices() throws {
        var w = triangle()
        let base = w.floats([0, 0, 99, 1, 0, 99, 0, 1], type: "VEC2")
        let view = try XCTUnwrap(w.accessors[base]["bufferView"] as? Int)
        w.bufferViews[view]["byteStride"] = 12
        w.accessors[base]["count"] = 3
        let indices = w.view(Data([1]))
        let values = w.floats([-2, 0.25], type: "VEC2")
        let replacement = try XCTUnwrap(w.accessors[values]["bufferView"] as? Int)
        w.accessors[base]["sparse"] = ["count": 1, "indices": ["componentType": 5121, "bufferView": indices], "values": ["bufferView": replacement]] as [String: Any]
        w.meshes[0]["primitives"] = [["attributes": ["POSITION": 0, "TEXCOORD_0": 1, "TEXCOORD_1": 2, "TEXCOORD_2": base], "material": 0]]
        w.materials = [material(set: 2, transform: ["scale": [2, 3]])]
        var options = GLTFImportOptions.untrusted
        options.maxReadComponents = 16
        let payload = try GLTFImporter.payload(from: w.glb(), options: options)
        XCTAssertEqual(payload.meshes.first?.texcoords, [0, 1, -4, 0.25, 0, -2])
        options.maxReadComponents -= 1
        XCTAssertThrowsError(try GLTFImporter.payload(from: w.glb(), options: options)) {
            guard case GLTFError.limitExceeded = $0 else { return XCTFail("unexpected \($0)") }
        }
    }

    private func malformed(_ w: GLTFWriter, line: UInt = #line) {
        XCTAssertThrowsError(try GLTFImporter.payload(from: w.glb()), line: line) {
            guard case GLTFError.malformed = $0 else { return XCTFail("unexpected \($0)", line: line) }
        }
    }

    func testRejectsMalformedTransformAndCoordinateSelectors() {
        var w = triangle()
        let invalid: [Any] = [false, NSNull(), ["rotation": true], ["rotation": "0"], ["scale": [1]],
                              ["scale": [1, 1e100]], ["offset": [1, 2, 3]], ["offset": [0, false]],
                              ["texCoord": -1], ["texCoord": 0.5], ["texCoord": true], ["texCoord": 2]]
        for transform in invalid {
            w.materials = [material(transform: transform)]
            malformed(w)
        }
        w.materials = [material(transform: ["offset": [0, 1]])]
        w.textures = []
        malformed(w)
        w.textures = [["source": 0]]
        for set in [-1, 0.5, 1e100] {
            w.materials = [material(set: set, transform: ["texCoord": 1])]
            malformed(w)
        }
    }

    func testRejectsBadSelectedAccessorBeforeExpansionAndNonfiniteResults() {
        var w = triangle()
        w.materials = [material(set: 1, transform: ["scale": [2, 1]])]
        let overflow = w.floats([0, 0, .greatestFiniteMagnitude, 0, 0, 1], type: "VEC2")
        let nonfinite = w.floats([0, 0, 1, .nan, 0, 1], type: "VEC2")
        let uint = w.uint32([0, 0, 1, 0, 0, 1], type: "VEC2")
        let normalizedFloat = w.floats([0, 0, 1, 0, 0, 1], type: "VEC2")
        w.accessors[normalizedFloat]["normalized"] = true
        let huge = w.accessors.count
        w.accessors.append(["type": "VEC2", "count": Int32.max, "componentType": 5126])
        for selected in [0, 99, overflow, nonfinite, uint, normalizedFloat, huge] {
            w.meshes[0]["primitives"] = [["attributes": ["POSITION": 0, "TEXCOORD_0": 1, "TEXCOORD_1": selected], "material": 0]]
            malformed(w)
        }
    }
}
