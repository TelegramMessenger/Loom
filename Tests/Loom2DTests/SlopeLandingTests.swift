import LoomGame
import XCTest
@testable import Loom2D

final class SlopeLandingTests: XCTestCase {
    private func slope(_ rise: Float) -> P2World {
        let world = P2World()
        let ground = world.createBody(P2BodyDef(type: .static))
        world.addShape(ground, .polygon([V2(20, 20 * rise), V2(-20, -20 * rise), V2(-20, 20 * rise)], radius: 0))
        return world
    }

    func testACharacterWalksDownASlopeAfterLandingOnItFromAnyHeight() {
        for rise: Float in [0.5, 1] {
            let world = slope(rise)
            let queries = P2PlatformerWorld(world: world, body: -1, category: 1, mask: .max)
            for offset in 0..<400 {
                var state = LoomPlatformerState(position: V2(0.3, -2.4 + Float(offset) * 0.0013))
                for step in 0..<120 {
                    LoomPlatformer.step(&state, input: LoomPlatformerInput(move: step < 60 ? 0 : 1), tuning: LoomPlatformerTuning(), gravity: 30,
                                        halfSize: V2(0.3, 0.4), dt: 1 / 60, world: queries)
                }
                XCTAssertTrue(state.grounded, "\(rise) \(offset)")
                XCTAssertGreaterThan(state.position.x, 3, "\(rise) \(offset)")
            }
        }
    }

    func testACastAlongATouchedFacePassesAndOneIntoItStops() throws {
        let world = slope(1)
        let outward = normalize(V2(1, -1)), along = normalize(V2(1, 1))
        let start = outward * 0.003
        func cast(_ motion: V2) -> LoomCastHit? {
            world.castBox(halfSize: V2(0.3, 0.4), from: start + V2(0.3, -0.4), translation: motion, ignore: -1, category: 1, mask: .max, oneWay: false)
        }
        XCTAssertNil(cast(along * 5))
        XCTAssertNil(cast(outward * 5))
        XCTAssertNil(cast(along * 5 - outward * 0.002))
        let hit = try XCTUnwrap(cast(along * 5 - outward * 0.01))
        XCTAssertEqual(hit.fraction, 0)
        XCTAssertEqual(dot(hit.normal, outward), 1, accuracy: 0.0001)
    }
}
