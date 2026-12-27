@testable import Loom3D
import LoomCore
import LoomSIMD
import XCTest

final class TerrainParticleReferenceTests: XCTestCase {
    func testARaggedGridFillsMissingSamplesAndRoundsBlockHeights() {
        let rows: [Value] = [.list([.double(-0.25), .double(0.25), .double(1.25), .int(42)]), .null, .list([.int(2000)])]
        let grid = TerrainGrid(LoomRecord(["size": .list([.int(2), .int(2)]), "style": "blocks",
            "height": ["case": "grid", "_0": .list(rows)]]), trust: .app)

        let samples = (0...2).flatMap { z in (0...2).map { grid.sample($0, z) } }

        XCTAssertEqual(grid.makeHeights(), [-0.25, 0.25, 1.25, 0, 0, 0, 1024, 0, 0])
        XCTAssertEqual(samples, [-0.5, 0.5, 1.5, 0, 0, 0, 1024, 0, 0])
        XCTAssertEqual(grid.surface(1, -1)?.height, 0.5)
        XCTAssertNil(grid.surface(Float(1).nextUp.nextUp, -1))
    }

    func testCardGridKeepsTheOrderOfItsCornersAndTriangles() {
        let mesh = Primitives.cardGrid(2)
        let corners: [F3] = [F3(-0.5, -0.5, 0), F3(0, -0.5, 0), F3(-0.5, 0, 0), .zero]

        XCTAssertEqual(mesh.vertices.map(\.position), corners.flatMap { p in
            [p, p + F3(0.5, 0, 0), p + F3(0.5, 0.5, 0), p + F3(0, 0.5, 0)]
        })
        XCTAssertEqual(mesh.indices, [0, 1, 2, 0, 2, 3, 4, 5, 6, 4, 6, 7, 8, 9, 10, 8, 10, 11, 12, 13, 14, 12, 14, 15])
        XCTAssertEqual(Set(mesh.vertices.map(\.normal)), [0x007F_0000])
        XCTAssertEqual(Set(mesh.vertices.map(\.color)), [0xFFFF_FFFF])
        XCTAssertEqual([mesh.lo, mesh.hi], [F3(-0.5, -0.5, 0), F3(0.5, 0.5, 0)])
        XCTAssertEqual(Primitives.cardGrid(Int.min).vertices, Primitives.card().vertices)
        XCTAssertEqual(Primitives.cardGrid(Int.max).triangles, 128 * 128 * 2)
    }

    func testRoundPrimitivesKeepTheirSeamsAndCaps() {
        let sphere = Primitives.sphere(segments: 4, rings: 2)
        let cylinder = Primitives.cylinder(segments: 4)

        XCTAssertEqual(sphere.vertices.count, 15)
        XCTAssertEqual(sphere.triangles, 16)
        XCTAssertEqual(Array(sphere.indices.prefix(6)), [0, 1, 5, 1, 6, 5])
        XCTAssertEqual(cylinder.vertices.count, 22)
        XCTAssertEqual(cylinder.triangles, 16)
        XCTAssertEqual(Array(cylinder.indices.dropFirst(24).prefix(3)), [10, 12, 11])
        XCTAssertEqual(Array(cylinder.indices.dropFirst(36).prefix(3)), [16, 17, 18])
        guard sphere.vertices.count == 15, cylinder.vertices.count == 22 else { return }
        XCTAssertEqual(cylinder.vertices[10].normal, 0x7F00)
        XCTAssertEqual(cylinder.vertices[16].normal, 0x8100)
        XCTAssertLessThan(simd_distance(sphere.vertices[5].position, sphere.vertices[9].position), 1e-6)
        XCTAssertLessThan(simd_distance(cylinder.vertices[0].position, cylinder.vertices[8].position), 1e-6)
        XCTAssertFalse(Primitives.sphere(segments: 257).isValidForUpload)
        XCTAssertFalse(Primitives.sphere(rings: 1).isValidForUpload)
        XCTAssertFalse(Primitives.cylinder(segments: 2).isValidForUpload)
    }

    func testFlightKeepsExactSeededSamplesAndEmitsBounceBeforeSplash() {
        var spec = ParticlesSpec3D(nil)
        spec.count = 8
        spec.seed = 7
        spec.area = F3(2, 0, 2)
        spec.velocityLow = F3(0, -2, 0)
        spec.velocityHigh = spec.velocityLow
        spec.cycle = spec.life
        spec.glyphs = Array("abcdefghijklmnop".utf8)
        spec.collide = true
        spec.bounce = 0.5
        spec.splashGlyphs = Array("RSTUVWXYZ".utf8)
        spec.splashCount = 3
        spec.splashLife = 1
        let heights = ParticleHeights3D()
        heights.rebuild(scene: Scene3DModel(), center: .zero, cell: 0.5)
        let system = ParticlesGPU(spec, count: spec.count, centre: F3(0, 1, 0), windVelocity: .zero, heights: heights)
        let flight = ParticleFlightProbe(system, heights: heights, time: 4096.25, eye: F3(0, 0, 3), right: F3(1, 0, 0), up: F3(0, 1, 0))

        let sample = flight.particle(3)
        let glyphs = (0..<flight.count).map { index in
            var bytes: [UInt8] = []
            flight.forEachCard(index) { bytes.append($0.code) }
            return String(decoding: bytes, as: UTF8.self)
        }

        XCTAssertEqual(sample.hash, 0xCA5C_EC65)
        XCTAssertEqual([sample.age, sample.start.x, sample.start.y, sample.start.z].map(\.bitPattern),
                       [0x3F19_5D42, 0xBF04_C0DA, 0x3F80_0000, 0xBEA1_B1A8])
        XCTAssertEqual(glyphs, ["", "e", "", "oWZV", "YUX", "j", "TTT", "c"])
    }
}
