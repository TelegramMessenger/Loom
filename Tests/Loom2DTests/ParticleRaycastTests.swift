import LoomDeformables
import LoomSIMD
import XCTest

final class ParticleRaycastTests: XCTestCase {
    private func vertical(_ x: Float, z: Float = 0) -> (SIMD3<Float>, SIMD3<Float>) {
        (SIMD3(x, -50, z), SIMD3(x, 50, z))
    }

    func testARayHitsARopeAllAlongItsLength() throws {
        for kind in [ParticleKind.rope, .chain] {
            for is3D in [false, true] {
                let body = ParticleBody(kind: kind, center: .zero, size: SIMD3(240, 8, 8), count: 24, is3D: is3D)
                for x in stride(from: Float(-119), through: 119, by: 1) {
                    let (start, end) = vertical(x)
                    let hit = try XCTUnwrap(body.raycast(from: start, to: end), "\(kind) \(x)")
                    XCTAssertEqual(hit.fraction, (50 - body.radius) / 100, accuracy: 0.0001, "\(kind) \(x)")
                    XCTAssertEqual(hit.normal.y, -1, accuracy: 0.001, "\(kind) \(x)")
                }
            }
        }
    }

    func testARayBesideARopeOrPastItsEndsMisses() {
        let body = ParticleBody(kind: .rope, center: .zero, size: SIMD3(240, 8, 8), count: 24, is3D: true)
        for (x, z) in [(Float(0), body.radius * 1.01), (5, -body.radius * 1.01), (120 + body.radius * 1.01, 0)] {
            let (start, end) = vertical(x, z: z)
            XCTAssertNil(body.raycast(from: start, to: end))
        }
        XCTAssertNil(body.raycast(from: SIMD3(-100, -10, 0), to: SIMD3(100, -10, 0)))
        XCTAssertNil(body.raycast(from: SIMD3(0, -50, 0), to: SIMD3(0, -10, 0)))
    }

    func testAShallowRayHitsARopeBetweenItsParticles() throws {
        let body = ParticleBody(kind: .rope, center: .zero, size: SIMD3(60, 8, 8), count: 4)
        let hit = try XCTUnwrap(body.raycast(from: SIMD3(-8, 4.005, 0), to: SIMD3(8, 3.995, 0)))
        XCTAssertEqual(hit.fraction, 0.5, accuracy: 0.001)
        XCTAssertEqual(hit.normal.y, 1, accuracy: 0.001)

        let long = ParticleBody(kind: .rope, center: .zero, size: SIMD3(6000, 0.25, 0.25), count: 4)
        let graze = try XCTUnwrap(long.raycast(from: SIMD3(-800, 0.13, 0), to: SIMD3(800, 0.12, 0)))
        XCTAssertEqual(graze.fraction, 0.5, accuracy: 0.01)
        XCTAssertEqual(graze.normal.y, 1, accuracy: 0.001)
    }

    func testALongRayBesideAThinRopeMisses() throws {
        let body = ParticleBody(kind: .rope, center: .zero, size: SIMD3(60, 0.25, 0.25), count: 4, is3D: true)
        XCTAssertNil(body.raycast(from: SIMD3(0, 0.25, -2048), to: SIMD3(0, 0.25, 2048)))
        XCTAssertNil(body.raycast(from: SIMD3(0, -4096, -4096), to: SIMD3(0, 1, 1.17699)))
        let hit = try XCTUnwrap(body.raycast(from: SIMD3(0, 0.1, -2048), to: SIMD3(0, 0.1, 2048)))
        XCTAssertEqual(hit.fraction, 0.5, accuracy: 0.0001)
        XCTAssertEqual(simd_length(hit.normal), 1, accuracy: 0.001)

        let thread = ParticleBody(kind: .rope, center: .zero, size: SIMD3(6000, 0.002, 0.002), count: 4, is3D: true)
        let far = try XCTUnwrap(thread.raycast(from: SIMD3(0, 0, -65536), to: SIMD3(0, 0, 65536)))
        XCTAssertEqual(far.normal.z, -1, accuracy: 0.001)
        for x in stride(from: Float(999), through: 1001, by: 0.25) {
            let near = try XCTUnwrap(thread.raycast(from: SIMD3(x, 0, -65536), to: SIMD3(x, 0, 65536)), "\(x)")
            XCTAssertEqual(near.normal.z, -1, accuracy: 0.001, "\(x)")
        }

        let thin = ParticleBody(kind: .rope, center: .zero, size: SIMD3(60, 0.02, 0.02), count: 4, is3D: true)
        let directions: [SIMD3<Float>] = [SIMD3(0, 0, 1), SIMD3(0, 0.6, 0.8), simd_normalize(SIMD3(0.3, 0.5, 0.7))]
        for direction in directions {
            let uneven = try XCTUnwrap(thin.raycast(from: direction * -3300, to: direction * 6700))
            XCTAssertEqual(uneven.fraction, 0.33, accuracy: 0.0001)
            XCTAssertEqual(simd_length(uneven.normal), 1, accuracy: 0.001)
            XCTAssertEqual(uneven.normal.x, 0, accuracy: 0.001)
        }
        let straight = try XCTUnwrap(thin.raycast(from: SIMD3(0, 0, -3300), to: SIMD3(0, 0, 6700)))
        XCTAssertEqual(straight.normal.z, -1, accuracy: 0.001)
    }

    func testARayHitsAShortLinkBetweenItsParticles() throws {
        let body = ParticleBody(kind: .rope, center: .zero, size: SIMD3(0.002, 0.00002, 0.00002), count: 32, is3D: true)
        for (a, b) in zip(body.positions, body.positions.dropFirst()) {
            let middle = (a + b) / 2
            XCTAssertGreaterThan(b.x - a.x, 2 * body.radius)
            let hit = try XCTUnwrap(body.raycast(from: middle - SIMD3(0, 0, 0.001), to: middle + SIMD3(0, 0, 0.001)))
            XCTAssertEqual(hit.fraction, 0.5 - body.radius / 0.002, accuracy: 0.0001)
            XCTAssertEqual(hit.normal.z, -1, accuracy: 0.001)
        }
    }

    func testARayStartingOnALinkHitsOnlyInwards() throws {
        let body = ParticleBody(kind: .rope, center: .zero, size: SIMD3(60, 8, 8), count: 4)
        let hit = try XCTUnwrap(body.raycast(from: SIMD3(0, 4, 0), to: SIMD3(1, 0, 0)))
        XCTAssertEqual(hit.fraction, 0)
        XCTAssertEqual(hit.normal.y, 1, accuracy: 0.001)
        XCTAssertNil(body.raycast(from: SIMD3(0, 4, 0), to: SIMD3(1, 8, 0)))
        XCTAssertNil(body.raycast(from: SIMD3(0, 3.5, 0), to: SIMD3(0, -20, 0)))
        XCTAssertNil(body.raycast(from: SIMD3(0, 14, 0), to: SIMD3(0, 4, 0)))
    }

    func testOnlyTheDrawnLinksOfABentChainStopARay() throws {
        for is3D in [false, true] {
            var body = ParticleBody(kind: .chain, center: .zero, size: SIMD3(60, 2, 2), count: 4, is3D: is3D, stiffness: 0)
            XCTAssertNotNil(body.beginGrab(at: SIMD3(-10, 0, 0)))
            body.updateGrab(SIMD3(-10, 40, 0))
            for _ in 0..<8 { body.step(gravity: .zero) }
            let a = body.positions[0], b = body.positions[1], c = body.positions[2]
            XCTAssertGreaterThan(b.y - max(a.y, c.y), 6 * body.radius)
            let link = (a + b) / 2, brace = (a + c) / 2
            let ahead = SIMD3<Float>(0, 0, 10)
            XCTAssertNotNil(body.raycast(from: link - ahead, to: link + ahead))
            XCTAssertEqual(body.raycast(from: brace - ahead, to: brace + ahead) == nil, is3D)
        }
    }

    func testARayAlongARopeHitsItsEnd() throws {
        let body = ParticleBody(kind: .rope, center: .zero, size: SIMD3(240, 8, 8), count: 24)
        let hit = try XCTUnwrap(body.raycast(from: SIMD3(-200, 0, 0), to: SIMD3(200, 0, 0)))
        XCTAssertEqual(hit.fraction, (80 - body.radius) / 400, accuracy: 0.0001)
        XCTAssertEqual(hit.normal.x, -1, accuracy: 0.001)
    }

    func testARayBetweenTheColumnsOfAFlatClothHitsItsThreads() throws {
        let body = ParticleBody(kind: .cloth, center: .zero, size: SIMD3(120, 120, 0), count: 25)
        let hit = try XCTUnwrap(body.raycast(from: SIMD3(15, -100, 0), to: SIMD3(15, 100, 0)))
        XCTAssertEqual(hit.fraction, (40 - body.radius) / 200, accuracy: 0.0001)
        XCTAssertEqual(hit.normal.y, -1, accuracy: 0.001)
    }

    func testARayPassesThroughATornRope() throws {
        var body = ParticleBody(kind: .rope, center: .zero, size: SIMD3(40, 8, 0), count: 4, tearRatio: 1.2)
        for _ in 0..<240 where body.edges.allSatisfy(\.intact) {
            body.step(gravity: .zero, acceleration: { point, _ in SIMD3(point.x < 0 ? -200_000 : 200_000, 0, 0) })
        }
        let edge = try XCTUnwrap(body.edges.first { !$0.intact })
        let middle = (body.positions[edge.a] + body.positions[edge.b]) / 2
        XCTAssertGreaterThan(abs(body.positions[edge.a].x - middle.x), body.radius)
        XCTAssertNil(body.raycast(from: middle - SIMD3(0, 50, 0), to: middle + SIMD3(0, 50, 0)))
    }
}
