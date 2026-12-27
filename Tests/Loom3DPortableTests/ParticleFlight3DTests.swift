@testable import Loom3D
import LoomCore
import LoomSIMD
import XCTest

final class ParticleFlight3DTests: XCTestCase {
    private let eye = F3(0, 0, 20), right = F3(1, 0, 0), up = F3(0, 1, 0)

    private func spec(_ fields: [String: Value]) -> ParticlesSpec3D { ParticlesSpec3D(.record(LoomRecord(fields))) }

    private func list(_ values: Double...) -> Value { .list(values.map(Value.double)) }

    private func flight(_ spec: ParticlesSpec3D, at time: Double, centre: F3 = .zero, wind: F3 = .zero, heights: ParticleHeights3D? = nil) -> ParticleFlightProbe {
        ParticleFlightProbe(ParticlesGPU(spec, count: spec.count, centre: centre, windVelocity: wind, heights: heights), heights: heights, time: time, eye: eye, right: right, up: up)
    }

    private func cards(_ flight: ParticleFlightProbe, _ index: Int) -> [ParticleCard3D] {
        var found: [ParticleCard3D] = []
        flight.forEachCard(index) { found.append($0) }
        return found
    }

    private func shaderHash(_ x: UInt32, _ y: UInt32) -> UInt32 {
        var h = x &* 2_376_512_323 &+ y &* 3_625_334_849
        h = (h ^ (h >> 15)) &* 739_982_445
        h = (h ^ (h >> 12)) &* 695_872_825
        return h ^ (h >> 15)
    }

    private func shaderRandom(_ h: UInt32, _ salt: UInt32) -> Double {
        var x = h ^ (salt &* 2_654_435_769)
        x = (x ^ (x >> 16)) &* 2_146_121_005
        x = (x ^ (x >> 15)) &* 2_221_713_035
        return Double((x ^ (x >> 16)) & 16_777_215) / 16_777_216
    }

    private func assertNear(_ a: F3, _ b: SIMD3<Double>, _ accuracy: Double = 1e-3, _ note: String = "", line: UInt = #line) {
        XCTAssertEqual(Double(a.x), b.x, accuracy: accuracy, note, line: line)
        XCTAssertEqual(Double(a.y), b.y, accuracy: accuracy, note, line: line)
        XCTAssertEqual(Double(a.z), b.z, accuracy: accuracy, note, line: line)
    }

    func testPlacesSizesColorsAndLivesFollowTheShaderFormulas() {
        let spec = spec(["count": .int(200), "seed": .int(7), "area": list(4, 6, 8), "velocity": .list([list(-1, -2, -3), list(1, 2, 3)]),
                         "gravity": list(0, -2, 1), "life": list(1, 3), "cycle": list(2, 5), "size": list(0.4, 0.1), "color": .list([.string("#ff0000"), .string("#0000ff")])])
        for time in [0.0, 0.7, 12.3] {
            let flight = flight(spec, at: time, centre: F3(1, 2, 3))
            var living = 0
            for index in 0..<200 {
                let h = shaderHash(UInt32(index), 7), r = (1...10).map { shaderRandom(h, UInt32($0)) }
                let life = 1 + 2 * r[0], cycle = max(life, 2 + 3 * r[1]), turns = time / cycle + r[2]
                let age = (turns - turns.rounded(.down)) * cycle, found = cards(flight, index)
                guard abs(age - life) > 1e-3, age > 1e-3 else { continue }
                XCTAssertEqual(found.count, age < life ? 1 : 0)
                guard let card = found.first else { continue }
                living += 1
                let start = SIMD3(1 + (r[3] - 0.5) * 4, 2 + (r[4] - 0.5) * 6, 3 + (r[5] - 0.5) * 8)
                let velocity = SIMD3(-1 + 2 * r[6], -2 + 4 * r[7], -3 + 6 * r[8])
                assertNear(card.centre, start + velocity * age + SIMD3(0, -2, 1) * (age * age / 2), 2e-3, "\(index) at \(time)")
                XCTAssertEqual(Double(simd_length(card.across)), 0.4 - 0.3 * age / life, accuracy: 1e-3)
                XCTAssertEqual(Double(simd_length(card.along)), 0.4 - 0.3 * age / life, accuracy: 1e-3)
                assertNear(card.color, SIMD3(1 - age / life, 0, age / life))
                XCTAssertEqual(card.code, 42)
            }
            XCTAssertGreaterThan(living, 50)
        }
    }

    func testDragWanderAndWindFollowTheShaderFormulas() {
        let spec = spec(["count": .int(40), "area": .double(1), "velocity": list(3, 0, 0), "gravity": list(0, -4, 0), "drag": .double(0.5), "wander": .double(0.7), "wind": .double(2), "life": .double(6)])
        let time = 2.5, flight = flight(spec, at: time, wind: F3(0, 0, 1.5))
        for index in 0..<40 {
            let h = shaderHash(UInt32(index), 1), r = (1...10).map { shaderRandom(h, UInt32($0)) }
            let turns = time / 6 + r[2], age = (turns - turns.rounded(.down)) * 6, phase = r[9] * 6.2831
            let start = SIMD3(r[3], r[4], r[5]) - 0.5, velocity = SIMD3(3.0, 0, 3), pull = SIMD3(0.0, -8, 0)
            let sway = SIMD3(sin(age * 1.7 + phase), sin(age * 1.3 + phase * 1.9) * 0.6, sin(age * 1.1 + phase * 2.7)) * 0.7
            guard age > 1e-2, age < 5.99 else { continue }
            let expected = start + pull * age + (velocity - pull) * ((1 - exp(-0.5 * age)) / 0.5) + sway
            assertNear(cards(flight, index)[0].centre, expected, 3e-3, "\(index)")
        }
    }

    func testCloudsAroundTheCameraWrapWithIt() {
        let spec = spec(["count": .int(100), "follow": .string("camera"), "area": list(10, 4, 6), "velocity": list(5, 0, -3), "life": .double(4)])
        for index in 0..<100 {
            let near = cards(flight(spec, at: 3), index)[0].centre, far = cards(flight(spec, at: 3, centre: F3(25, 0, -40)), index)[0].centre
            XCTAssertLessThanOrEqual(abs(near.x), 5.001)
            XCTAssertLessThanOrEqual(abs(near.z), 5.001)
            for moved in [(far.x - near.x) / 10, (far.z - near.z) / 10] { XCTAssertEqual(moved, moved.rounded(), accuracy: 1e-3) }
        }
    }

    func testTheClockStaysContinuousWhenItWraps() {
        let spec = spec(["count": .int(60), "velocity": list(0, -1, 0), "life": list(2, 3), "cycle": list(3, 4)])
        let before = flight(spec, at: 4095.999), after = flight(spec, at: 4096.001)
        var compared = 0
        for index in 0..<60 {
            guard let a = cards(before, index).first, let b = cards(after, index).first else { continue }
            guard before.particle(index).age < after.particle(index).age else { continue }
            compared += 1
            XCTAssertEqual(a.centre.y, b.centre.y, accuracy: 0.01)
        }
        XCTAssertGreaterThan(compared, 20)
    }

    func testStreaksPointAlongTheirMotionAndShortenFarAway() throws {
        let spec = spec(["count": .int(30), "area": .double(1), "velocity": list(0, -10, 0), "life": .double(1), "size": .double(0.1), "stretch": .double(0.05), "farFade": .double(1)])
        let flight = flight(spec, at: 0.4)
        for index in 0..<30 {
            let card = try XCTUnwrap(cards(flight, index).first)
            let distance = simd_length(eye - card.centre), far = min(1, max(0, (distance - 3) / 25))
            XCTAssertEqual(card.along.y, -(0.1 + 0.5 * (1 - 0.6 * far)), accuracy: 1e-3)
            XCTAssertEqual(simd_length(card.across), 0.1, accuracy: 1e-4)
            XCTAssertEqual(card.color.x, 1 - 0.65 * far, accuracy: 1e-3)
            XCTAssertTrue(card.isNarrow)
        }
    }

    func testDropsLandOnTheGroundBounceAndSplash() throws {
        let scene = Scene3DModel(), heights = ParticleHeights3D()
        heights.rebuild(scene: scene, center: .zero, cell: 0.5)
        let fields: [String: Value] = ["count": .int(200), "at": list(0, 2, 0), "area": list(4, 0.1, 4), "velocity": list(0, -2, 0), "life": .double(3), "collide": .bool(true),
                                       "splash": .record(LoomRecord(["glyphs": .string("."), "count": .int(2), "size": .double(0.2), "life": .double(0.5)]))]
        let flight = flight(spec(fields), at: 5, centre: F3(0, 2, 0), heights: heights)
        var falling = 0, splashing = 0, gone = 0
        for index in 0..<200 {
            let drop = flight.particle(index), landing = try XCTUnwrap(flight.landing(drop)), found = cards(flight, index), since = drop.age - landing
            XCTAssertEqual(landing, drop.start.y / 2, accuracy: 0.004)
            guard abs(since) > 1e-3, abs(since - 0.5) > 1e-3 else { continue }
            if since < 0 {
                falling += 1
                XCTAssertEqual(found.map(\.code), [42])
                XCTAssertGreaterThan(found[0].centre.y, 0)
            } else if since < 0.5 {
                splashing += 1
                XCTAssertEqual(found.map(\.code), [46, 46])
                XCTAssertEqual(found[0].centre.y, 0.02 + since / 0.5 * 0.04, accuracy: 1e-3)
                XCTAssertEqual(simd_length(found[0].across), 0.2 * (0.6 + 0.6 * since / 0.5), accuracy: 1e-3)
                XCTAssertEqual(found[0].color.x, 1 - since / 0.5 * 0.6, accuracy: 1e-3)
            } else {
                gone += 1
                XCTAssertTrue(found.isEmpty)
            }
        }
        XCTAssertGreaterThan(min(falling, splashing, gone), 5)
        XCTAssertEqual((0..<200).map { cards(flight, $0).map(\.centre) }, (0..<200).map { cards(self.flight(spec(fields), at: 5, centre: F3(0, 2, 0), heights: heights), $0).map(\.centre) })
        var bouncy = fields
        bouncy["splash"] = nil
        bouncy["bounce"] = .double(0.8)
        let hopping = self.flight(spec(bouncy), at: 5, centre: F3(0, 2, 0), heights: heights)
        var hops = 0
        for index in 0..<200 {
            let drop = hopping.particle(index), since = drop.age - (hopping.landing(drop) ?? 0)
            guard since > 1e-3, since < 0.349 else { continue }
            hops += 1
            XCTAssertEqual(cards(hopping, index)[0].centre.y, 0.4 * sin(3.14159 * since / 0.35), accuracy: 0.006)
        }
        XCTAssertGreaterThan(hops, 5)
    }
}
