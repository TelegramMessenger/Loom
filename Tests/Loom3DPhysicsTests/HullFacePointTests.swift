@testable import Loom3DPhysics
import XCTest

final class HullFacePointTests: XCTestCase {
    private func corners() -> [V3] {
        var out: [V3] = []
        for x: Float in [-1, 1] { for y: Float in [-1, 1] { for z: Float in [-1, 1] { out.append(V3(x, y, z)) } } }
        return out
    }

    func testABoxRestsOnAHullWithAPointInsideItsTopFace() {
        var def = P3WorldDef()
        def.workers = 1
        let world = P3World(def)
        world.watchdog.enabled = false
        let ground = world.createBody(P3BodyDef(type: .static))
        world.addShape(ground, .hull(points: [V3(0, 1, 0)] + corners()))
        let box = world.createBody(P3BodyDef(type: .dynamic, position: V3(-0.6, 1.1, -0.2)))
        world.addShape(box, .box(halfExtents: V3(repeating: 0.1)))
        for _ in 0..<60 { world.step(1 / 60) }
        XCTAssertEqual(world.position(box).y, 1.1, accuracy: 0.02)
    }

    private func fall(_ points: [V3], from place: V3, on ground: V3 = V3(repeating: 0.5)) -> (world: P3World, body: Int32) {
        var def = P3WorldDef()
        def.workers = 1
        let world = P3World(def)
        world.watchdog.enabled = false
        world.addShape(world.createBody(P3BodyDef(type: .static)), .box(halfExtents: ground))
        let body = world.createBody(P3BodyDef(type: .dynamic, position: place))
        world.addShape(body, .hull(points: points))
        return (world, body)
    }

    func testAHullOverTheRimOfABoxTouchesIt() {
        let pastTheRim = [V3(0.2, 0, -0.3), V3(0.2, 0.2, -0.3), V3(-0.1, 0, -0.1), V3(-0.1, -0.1, 0.3)]
        let onTheTop = [V3(0.1, 0.2, 0.2), V3(-0.1, 0.2, 0.3), V3(-0.3, -0.1, -0.2), V3(-0.1, 0, 0.1)]
        for (points, place) in [(pastTheRim, V3(0.5, 0.5, -0.5)), (onTheTop, V3(0.4, 0.5, -0.2))] {
            let (world, body) = fall(points, from: place)
            world.step(1 / 60)
            XCTAssertEqual(world.touchingContactCount, 1, "\(place)")
            XCTAssertGreaterThan(world.position(body).y, place.y, "\(place)")
        }
    }

    func testAHullLiesStillOnAFloor() {
        var random = P3Scenes.Random(5)
        for corners in [8, 16] {
            for start in 0..<20 {
                let points = (0..<corners).map { _ in norm3(V3(random.range(-1, 1), random.range(-1, 1), random.range(-1, 1))) * 0.3 }
                let (world, body) = fall(points, from: V3(0, 0.9, 0), on: V3(20, 0.5, 20))
                for _ in 0..<600 { world.step(1 / 60) }
                XCTAssertFalse(world.isAwake(body), "\(corners) corners, start \(start)")
                XCTAssertGreaterThan(points.map { world.position(body).y + world.rotation(body).act($0).y }.min()!, 0.49, "\(corners) corners, start \(start)")
            }
        }
    }
}
