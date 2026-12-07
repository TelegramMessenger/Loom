import XCTest
import AppKit
import simd
@testable import Loom3D
@testable import LoomUI
import LoomCompiler
import LoomCore
import LoomModelPayload

final class ModelPartTests: XCTestCase {
    static let boxes: [(name: String, center: F3, material: Int32)] = [
        ("entry.a", F3(-2, 0.5, 0), 0),
        ("entry.b", F3(0, 0.5, 0), 1),
        ("entry.c", F3(2, 0.5, 0), 0),
        ("entry.c.top", F3(2, 1.5, 0), 1),
    ]

    static func payload() -> ModelPreviewPayload {
        let parents: [Int32] = [-1, 0, 0, 0, 3]
        var joints = [ModelPreviewPayload.Joint(name: "root", parentIndex: -1, bindTranslation: .zero, bindRotation: SIMD4(0, 0, 0, 1), bindScale: F3(1, 1, 1), inverseBindMatrix: matrix_identity_float4x4)]
        for (i, b) in boxes.enumerated() {
            joints.append(.init(name: b.name, parentIndex: parents[i + 1], bindTranslation: .zero, bindRotation: SIMD4(0, 0, 0, 1), bindScale: F3(1, 1, 1), inverseBindMatrix: matrix_identity_float4x4))
        }
        var meshes: [ModelPreviewPayload.Mesh] = []
        for material in Int32(0) ... 1 {
            var positions: [Float] = [], normals: [Float] = [], uvs: [Float] = [], indices: [UInt32] = [], jointIndices: [UInt16] = [], weights: [Float] = []
            for (i, b) in boxes.enumerated().reversed() where b.material == material {
                for face in 0 ..< 6 {
                    let axis = face / 2, sign: Float = face % 2 == 0 ? 1 : -1
                    var n = F3.zero
                    n[axis] = sign
                    let u = F3(axis == 0 ? 0 : 1, axis == 0 ? 1 : 0, 0), v = simd_cross(n, u)
                    let base = UInt32(positions.count / 3)
                    for (du, dv) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(Float, Float)] {
                        let p = b.center + (n + u * du + v * dv) * 0.5
                        positions += [p.x, p.y, p.z]
                        normals += [n.x, n.y, n.z]
                        uvs += [0, 0]
                        jointIndices += [UInt16(i + 1), 0, 0, 0]
                        weights += [1, 0, 0, 0]
                    }
                    indices += [base, base + 1, base + 2, base, base + 2, base + 3]
                }
            }
            meshes.append(.init(positions: positions, normals: normals, texcoords: uvs, indices: indices, material: material, jointIndices: jointIndices, jointWeights: weights))
        }
        let materials = [SIMD4<Float>(0.8, 0.3, 0.2, 1), SIMD4<Float>(0.2, 0.6, 0.3, 1)].map {
            ModelPreviewPayload.Material(color: $0, metalness: 0, roughness: 0.6, texture: -1, lighting: .physicallyBased, isDoubleSided: false)
        }
        return ModelPreviewPayload(meshes: meshes, materials: materials, textures: [], skeleton: .init(joints: joints), animations: [])
    }

    override func setUp() {
        Loom3D.install()
        ModelLibrary.register(name: "parts.glb", payload: Self.payload())
    }

    func testPartsAreContiguousIndexRangesOfTheirSubtree() throws {
        let asset = try Model3DAsset(id: "parts", payload: Self.payload())
        let original = Self.payload()
        for (sub, mesh) in zip(asset.submeshes, original.meshes) {
            func triangles(_ i: [UInt32]) -> [[UInt32]] { stride(from: 0, to: i.count, by: 3).map { [i[$0], i[$0 + 1], i[$0 + 2]] }.sorted { $0.lexicographicallyPrecedes($1) } }
            XCTAssertEqual(triangles(sub.indices), triangles(mesh.indices), "grouping only reorders whole triangles")
        }
        let a = try XCTUnwrap(asset.part(named: "entry.a"))
        XCTAssertEqual(a.triangles, 12)
        XCTAssertEqual(a.pieces.map(\.submesh), [0])
        XCTAssertEqual(a.lo, F3(-2.5, 0, -0.5))
        XCTAssertEqual(a.hi, F3(-1.5, 1, 0.5))
        let b = try XCTUnwrap(asset.part(named: "entry.b"))
        XCTAssertEqual(b.pieces.map(\.submesh), [1])
        let c = try XCTUnwrap(asset.part(named: "entry.c"))
        XCTAssertEqual(c.triangles, 24, "a node's part includes its children")
        XCTAssertEqual(Set(c.pieces.map(\.submesh)), [0, 1])
        XCTAssertEqual(c.hi.y, 2)
        XCTAssertEqual(try XCTUnwrap(asset.part(named: "root")).triangles, 48)
        XCTAssertNil(asset.part(named: "entry.z"))
        XCTAssertTrue(asset.part(named: "entry.a") === a, "parts are cached per asset")
        for piece in a.pieces + b.pieces + c.pieces {
            let sub = asset.submeshes[piece.submesh]
            XCTAssertEqual(piece.indexStart % 3, 0)
            XCTAssertLessThanOrEqual(piece.indexStart + piece.indexCount, sub.indices.count)
        }
    }

    func view(_ body: String) throws -> (LoomView, LoomScenePlugin) {
        let doc = try LoomCompiler.compile("""
        state shown = 0
        Scene3D(camera: .perspective(fov: 40, position: [0, 3, 8], target: [0, 0.5, 0]), shadows: false) {
        \(body)
        }.frame(width: 320, height: 200)
        """)
        let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 320, height: 200), trust: .app)
        v.startSources()
        v.updateNow()
        let p = try XCTUnwrap(v.plugin(LoomScenePlugin.self))
        p.scene.update()
        return (v, p)
    }

    func testAPartInstanceDrawsBoundsAndPicksOnlyThatPart() throws {
        let (_, p) = try view("""
            Model("parts.glb").part("entry.b").position([0, 0, 0]).id("b")
        """)
        let n = try XCTUnwrap(p.scene.node("b"))
        XCTAssertTrue(n.hasBounds)
        XCTAssertEqual(n.lo.x, -0.5, accuracy: 1e-4)
        XCTAssertEqual(n.hi.x, 0.5, accuracy: 1e-4)
        XCTAssertEqual(p.scene.pick(origin: F3(0, 5, 0), direction: F3(0, -1, 0))?.id, "b")
        XCTAssertNil(p.scene.pick(origin: F3(-2, 5, 0), direction: F3(0, -1, 0)), "the other entries aren't there")
        XCTAssertNil(p.scene.pick(origin: F3(2, 5, 0), direction: F3(0, -1, 0)))
    }

    func testAnUnknownPartDrawsNothingAndIsReported() throws {
        let (_, p) = try view("""
            Model("parts.glb").part("entry.missing").id("m")
        """)
        let n = try XCTUnwrap(p.scene.node("m"))
        XCTAssertFalse(n.hasBounds)
        XCTAssertNil(p.scene.pick(origin: F3(0, 5, 0), direction: F3(0, -1, 0)))
        XCTAssertEqual(p.scene.missingParts, ["parts.glb has no part entry.missing"])
    }

    func testPartInstancesDrawOnlyTheirTriangles() throws {
        let (_, whole) = try view("""
            for i in range(6) key i { Model("parts.glb").position([0, 0, i * -3]) }
        """)
        guard let wholeRenderer = whole.renderer else { throw XCTSkip("Metal is unavailable") }
        whole.render(dt: 0)
        XCTAssertEqual(wholeRenderer.stats.triangles, 6 * 48)
        let (v, parts) = try view("""
            for i in range(6) key i { Model("parts.glb").part(i % 2 == shown ? "entry.a" : "entry.c").position([0, 0, i * -3]) }
        """)
        let renderer = try XCTUnwrap(parts.renderer)
        parts.render(dt: 0)
        XCTAssertEqual(renderer.stats.triangles, 3 * 12 + 3 * 24, "each instance counts only its part")
        XCTAssertEqual(renderer.stats.drawCalls, 3, "one instanced draw per part piece: entry.a in one submesh, entry.c in two")
        v.runtime.set("shown", .int(1))
        v.updateNow()
        parts.render(dt: 0)
        XCTAssertEqual(renderer.stats.triangles, 3 * 24 + 3 * 12, "switching parts swaps ranges")
    }

    func testSceneTimeIsReadableAndRounded() throws {
        let doc = try LoomCompiler.compile("""
        import g3d
        state t = -1.0
        on tick(dt) { t = g3d.time() }
        Scene3D(background: "#000000") { Mesh(.box) }.frame(width: 100, height: 100)
        """)
        let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 100, height: 100), trust: .app)
        v.startSources()
        v.updateNow()
        let p = try XCTUnwrap(v.plugin(LoomScenePlugin.self))
        for _ in 0 ..< 7 { p.tick(1.0 / 60.0) }
        let t = v.runtime.value(of: "t")?.asDouble ?? -1
        XCTAssertEqual(t, (p.scene.time * 10000).rounded() / 10000, accuracy: 1e-9)
        XCTAssertEqual(t, 7.0 / 60.0, accuracy: 1e-4)
        XCTAssertEqual(t * 10000, (t * 10000).rounded(), accuracy: 1e-6, "rounded to 0.1 ms")
    }
}
