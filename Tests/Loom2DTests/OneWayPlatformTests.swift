import LoomGame
import XCTest
@testable import Loom2D

final class OneWayPlatformTests: XCTestCase {
    private let halfSize = V2(0.3, 0.4)

    private func world(oneWay: Bool, slope: Float? = nil, type: P2BodyType = .static) -> P2World {
        let world = P2World()
        let ground = world.createBody(P2BodyDef(type: type))
        var platform = P2ShapeDef()
        platform.oneWay = oneWay
        world.addShape(ground, .box(halfWidth: 20, halfHeight: 0.1, center: V2(21, 1.1), angle: 0, radius: 0), platform)
        if let slope { world.addShape(ground, .polygon([V2(1, 1), V2(-9, 1 - 10 * slope), V2(-9, 1)], radius: 0)) }
        return world
    }

    private func run(_ world: P2World, from position: V2, standingOn normal: V2? = nil, move: Float, steps: Int) -> LoomPlatformerState {
        var state = LoomPlatformerState(position: position)
        if let normal {
            state.grounded = true
            state.groundNormal = normal
        }
        let queries = P2PlatformerWorld(world: world, body: -1, category: 1, mask: .max)
        for _ in 0..<steps {
            LoomPlatformer.step(&state, input: LoomPlatformerInput(move: move), tuning: LoomPlatformerTuning(), gravity: 30,
                                halfSize: halfSize, dt: 1 / 60, world: queries)
        }
        return state
    }

    func testWalkingDownASlopeReachesTheOneWayPlatformAtItsFoot() {
        for slope: Float in [0.1, 1.0 / 3, 0.6, 1] {
            let ramp = world(oneWay: true, slope: slope), normal = normalize(V2(slope, -1))
            for offset in 0..<100 {
                let corner = -3 - Float(offset) * 0.0011
                let start = V2(corner + halfSize.x, 1 - (1 - corner) * slope - halfSize.y) + normal * 0.01
                let state = run(ramp, from: start, standingOn: normal, move: 1, steps: 90)
                XCTAssertTrue(state.groundOneWay, "\(slope) \(offset)")
                XCTAssertEqual(state.position.y, 1 - halfSize.y - 0.005, accuracy: 0.0061, "\(slope) \(offset)")
                XCTAssertGreaterThan(state.position.x, 2, "\(slope) \(offset)")
            }
        }
    }

    func testFallingBodiesLandOnAOneWayPlatformFromAnyHeight() {
        let flat = world(oneWay: true)
        for offset in 0..<400 {
            let start = V2(5, -1 + Float(offset) * 0.0007)
            let state = run(flat, from: start, move: 0, steps: 90)
            XCTAssertTrue(state.groundOneWay, "\(offset)")
            XCTAssertEqual(state.position.y, 1 - halfSize.y - 0.005, accuracy: 0.0061, "\(offset)")
        }
    }

    func testABoxJustAboveAOneWayPlatformTouchesItAndAnOverlappingOnePasses() throws {
        let flat = world(oneWay: true, type: .kinematic)
        func cast(gap: Float, by motion: V2 = V2(0, 0.25)) -> LoomCastHit? {
            flat.castBox(halfSize: halfSize, from: V2(5, 1 - halfSize.y - gap), translation: motion, ignore: -1, category: 1, mask: .max, oneWay: true)
        }
        let touching = try XCTUnwrap(cast(gap: 0.003))
        XCTAssertEqual(touching.fraction, 0)
        XCTAssertEqual(touching.normal.y, -1, accuracy: 0.001)
        XCTAssertNil(cast(gap: 0.003, by: V2(0, -0.25)))
        XCTAssertNil(cast(gap: 0.003, by: V2(1, 0)))
        XCTAssertNil(cast(gap: -0.003))
        XCTAssertNil(cast(gap: -0.1))
        XCTAssertNil(cast(gap: -0.5))
    }

    func testABoxBesideTheCornerOfAOneWayPlatformPasses() {
        let flat = world(oneWay: true, type: .kinematic)
        func cast(from start: V2 = V2(0.698, 0.597), by motion: V2, halfSize: V2 = V2(0.3, 0.4)) -> LoomCastHit? {
            flat.castBox(halfSize: halfSize, from: start, translation: motion, ignore: -1, category: 1, mask: .max, oneWay: true)
        }
        XCTAssertNil(cast(by: V2(-0.1, 0.014)))
        XCTAssertNil(cast(by: V2(0.01, 0.25)))
        XCTAssertNil(cast(from: V2(0.75, 0.5), by: V2(-0.05, 0.1), halfSize: V2(0.25, 0.5)))
        XCTAssertNil(cast(from: V2(0.6968, 0.5976), by: V2(0.1, 0.05)))
        for motion in [V2(-0.1, 0.075), V2(0.1, 0.075)] {
            XCTAssertEqual(cast(from: V2(0.8125, 0.5), by: motion, halfSize: V2(0.25, 0.5))?.normal, V2(0, -1))
        }
        for x: Float in [0.7001, 0.71, 41.29, 41.2999] {
            for side: Float in [-0.1, 0, 0.1] {
                XCTAssertEqual(cast(from: V2(x, 0.5976), by: V2(side, 0.05))?.normal.y ?? 0, -1, accuracy: 0.001, "\(x) \(side)")
            }
        }
    }
    func testABoxBesideTheRoundedEndOfAOneWayPlatformPasses() {
        let world = P2World()
        var platform = P2ShapeDef()
        platform.oneWay = true
        world.addShape(world.createBody(P2BodyDef(type: .static)), .capsule(V2(1.1, 1.1), V2(4.9, 1.1), radius: 0.1), platform)
        func cast(from x: Float, by motion: V2) -> LoomCastHit? {
            world.castBox(halfSize: halfSize, from: V2(x, 0.599), translation: motion, ignore: -1, category: 1, mask: .max, oneWay: true)
        }
        XCTAssertNil(cast(from: 0.78, by: V2(-0.1, 0.014)))
        XCTAssertNil(cast(from: 5.22, by: V2(0.1, 0.014)))
        XCTAssertEqual(cast(from: 0.82, by: V2(0, 0.014))?.normal, V2(0, -1))
        XCTAssertEqual(cast(from: 3, by: V2(0.1, 0.014))?.normal, V2(0, -1))
    }
    func testABoxBesideTheTopCornerOfATiltedOneWayPlatformPasses() {
        let world = P2World()
        var platform = P2ShapeDef()
        platform.oneWay = true
        let c = cos(Float.pi / 9), s = sin(Float.pi / 9)
        world.addShape(world.createBody(P2BodyDef(type: .static)), .polygon([V2(0, 1), V2(4 * c, 1 + 4 * s), V2(4 * c - 0.2 * s, 1 + 4 * s + 0.2 * c), V2(-0.2 * s, 1 + 0.2 * c)], radius: 0), platform)
        for (from, motion) in [(V2(-0.304, 0.599), V2(0, 0.1)), (V2(-0.302, 0.597), V2(-0.1, 0.05))] {
            XCTAssertNil(world.castBox(halfSize: halfSize, from: from, translation: motion, ignore: -1, category: 1, mask: .max, oneWay: true))
        }
    }
}
