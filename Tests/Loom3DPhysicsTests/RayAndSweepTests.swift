import XCTest
import LoomSIMD
@testable import Loom3DPhysics

final class RayAndSweepTests: XCTestCase {
    private struct Numbers: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state ^ (state >> 31)
        }
        mutating func point(_ size: Float) -> V3 {
            V3(.random(in: -size...size, using: &self), .random(in: -size...size, using: &self), .random(in: -size...size, using: &self))
        }
    }

    private func world(_ workers: Int = 1) -> P3World {
        var definition = P3WorldDef()
        definition.gravity = .zero
        definition.workers = workers
        let world = P3World(definition)
        world.watchdog.enabled = false
        return world
    }

    func testRayFindsTheNearestOfManyShapes() {
        var numbers = Numbers(state: 7)
        let all = world()
        var alone: [P3World] = []
        for i in 0..<120 {
            let place = P3BodyDef(type: i % 3 == 0 ? .dynamic : .static, position: numbers.point(8))
            let shape: P3Geometry = i % 2 == 0 ? .sphere(radius: 0.4) : i % 4 == 1 ? .box(halfExtents: V3(0.5, 0.3, 0.7)) : .capsule(halfHeight: 0.4, radius: 0.3)
            alone.append(world())
            for target in [all, alone[i]] { target.addShape(target.createBody(place), shape) }
        }
        var hits = 0
        for _ in 0..<800 {
            let start = numbers.point(10), end = numbers.point(10)
            let expected = alone.compactMap { $0.rayCastClosest(from: start, to: end) }.min { $0.fraction < $1.fraction }
            let found = all.rayCastClosest(from: start, to: end)
            XCTAssertEqual(found?.fraction, expected?.fraction)
            XCTAssertEqual(found?.point, expected?.point)
            XCTAssertEqual(found?.normal, expected?.normal)
            if found != nil { hits += 1 }
        }
        XCTAssertGreaterThan(hits, 100)
    }

    func testFastBodyWithASensorStopsAtAThinPlate() {
        let world = world()
        world.addShape(world.createBody(P3BodyDef(type: .static)), .box(halfExtents: V3(0.05, 3, 3)))
        let body = world.createBody(P3BodyDef(type: .dynamic, position: V3(-2, 0, 0)))
        world.addShape(body, .sphere(radius: 0.1))
        world.addShape(body, .sphere(radius: 1), P3ShapeDef(density: 0, isSensor: true))
        world.setLinearVelocity(body, V3(300, 0, 0))
        world.step(1 / 60)
        XCTAssertEqual(world.position(body).x, -0.15, accuracy: 0.02)
    }

    private func bullets(_ workers: Int) -> [V3] {
        var numbers = Numbers(state: 3)
        let world = world(workers)
        for axis in 0..<3 {
            for side in [Float(-10.5), 10.5] {
                var center = V3.zero, half = V3(repeating: 11)
                center[axis] = side
                half[axis] = 0.5
                world.addShape(world.createBody(P3BodyDef(type: .static, position: center)), .box(halfExtents: half))
            }
        }
        for _ in 0..<60 { world.addShape(world.createBody(P3BodyDef(type: .static, position: numbers.point(8))), .box(halfExtents: V3(0.4, 0.4, 0.4))) }
        let bodies = (0..<160).map { _ -> Int32 in
            var definition = P3BodyDef(type: .dynamic, position: numbers.point(9))
            definition.bullet = true
            definition.linearVelocity = numbers.point(40)
            let body = world.createBody(definition)
            world.addShape(body, .sphere(radius: 0.1), P3ShapeDef(friction: 0, restitution: 1))
            return body
        }
        var fastest = 0
        for _ in 0..<240 {
            world.step(1 / 60)
            fastest = max(fastest, world.fast.count)
        }
        XCTAssertGreaterThan(fastest, 64)
        return bodies.map(world.position)
    }

    func testBulletsStopAtWallsTheSameWithAnyNumberOfWorkers() {
        let positions = bullets(1)
        XCTAssertGreaterThan(positions.filter { max(abs($0.x), abs($0.y), abs($0.z)) < 10 }.count, 140)
        XCTAssertEqual(positions, bullets(4))
    }
}
