import XCTest
import LoomSIMD
@testable import Loom3DPhysics

final class IslandSleepTests: XCTestCase {
    private func box(_ world: P3World, _ x: Float, _ y: Float, _ type: P3BodyType = .dynamic) -> Int32 {
        let body = world.createBody(P3BodyDef(type: type, position: V3(x, y, 0)))
        world.addShape(body, .box(halfExtents: V3(0.5, 0.5, 0.5)))
        return body
    }

    private func ground(_ world: P3World) {
        world.addShape(world.createBody(P3BodyDef(type: .static, position: V3(0, -0.5, 0))), .box(halfExtents: V3(100, 0.5, 100)))
    }

    private func touchingPairs(_ world: P3World) -> [(Int32, Int32)] {
        var pairs: [(Int32, Int32)] = []
        for i in 0..<world.contacts.count {
            let contact = world.contacts[i]
            if contact.flags & (P3ContactFlags.touching | P3ContactFlags.sensor) == P3ContactFlags.touching { pairs.append((contact.bodyA, contact.bodyB)) }
        }
        return pairs
    }

    private func islands(_ world: P3World, _ pairs: [(Int32, Int32)]) -> [[Int32]] {
        let dynamic = (0..<Int32(world.sims.count)).filter { world.isValid($0) && world.sims[$0].type == .dynamic }
        var neighbours: [Int32: [Int32]] = [:]
        for (a, b) in pairs where dynamic.contains(a) && dynamic.contains(b) {
            neighbours[a, default: []].append(b)
            neighbours[b, default: []].append(a)
        }
        var seen = Set<Int32>()
        return dynamic.compactMap { first in
            guard seen.insert(first).inserted else { return nil }
            var island = [first], next = 0
            while next < island.count {
                island += (neighbours[island[next]] ?? []).filter { seen.insert($0).inserted }
                next += 1
            }
            return island
        }
    }

    private func expectedAwake(_ world: P3World) -> Set<Int32> {
        var pairs = touchingPairs(world)
        var timers = (0..<world.sims.count).map { world.sims[$0].sleepTime }
        for (a, b) in pairs {
            if world.sims[a].type == .kinematic, world.linearVelocity(a) != .zero { timers[Int(b)] = 0 }
            if world.sims[b].type == .kinematic, world.linearVelocity(b) != .zero { timers[Int(a)] = 0 }
        }
        for i in 0..<world.joints.count where world.joints[i].alive {
            pairs.append((world.joints[i].bodyA, world.joints[i].bodyB))
            if world.joints[i].motorEnabled { timers[Int(world.joints[i].bodyA)] = 0; timers[Int(world.joints[i].bodyB)] = 0 }
        }
        var awake = Set((0..<Int32(world.sims.count)).filter { world.sims[$0].type == .kinematic && world.isAwake($0) && timers[Int($0)] < 0.5 })
        for island in islands(world, pairs) {
            guard let least = island.filter({ world.isAwake($0) }).map({ timers[Int($0)] }).min(), least < 0.5 else { continue }
            awake.formUnion(island)
        }
        return awake
    }

    func testIslandsSleepAndWakeAsAWhole() {
        let world = P3World()
        world.watchdog.enabled = false
        world.def.enableSleep = false
        ground(world)
        var boxes: [Int32] = []
        for column in 0..<12 { for row in 0..<4 { boxes.append(box(world, Float(column) * 3 - 18, 0.5 + Float(row))) } }
        let lift = box(world, 24, 0.5, .kinematic)
        let rider = box(world, 24, 1.5)
        world.createJoint(P3JointDef(type: .distance, bodyA: boxes[3], bodyB: boxes[7]))
        var hinge = P3JointDef(type: .hinge, bodyA: boxes[11], bodyB: boxes[15])
        hinge.enableMotor = true
        hinge.motorSpeed = 0.01
        hinge.maxMotorForce = 0.01
        let motor = world.createJoint(hinge)
        var fellAsleep = 0, wokenByNeighbour = 0
        for step in 0..<1200 {
            if step % 90 == 60 { world.wake(boxes[(step / 90 * 7) % boxes.count]) }
            if step == 200 { world.setLinearVelocity(lift, V3(0, 0.02, 0)) }
            if step == 500 { world.setLinearVelocity(lift, .zero) }
            if step == 600 { world.destroyJoint(motor) }
            if step == 700 { world.destroyBody(boxes[20]) }
            if step == 800 { boxes.append(box(world, 0, 12)) }
            world.step(1 / 60)
            guard world.awake.count > 0 else { continue }
            let before = Set((0..<Int32(world.sims.count)).filter { world.isAwake($0) })
            let expected = expectedAwake(world)
            world.sleepIslands(1 / 60)
            let after = Set((0..<Int32(world.sims.count)).filter { world.isAwake($0) })
            XCTAssertEqual(after, expected, "step \(step)")
            XCTAssertEqual(world.awakeBodyCount, expected.count, "step \(step)")
            fellAsleep += before.subtracting(after).count
            wokenByNeighbour += after.subtracting(before).count
        }
        XCTAssertGreaterThan(fellAsleep, 50)
        XCTAssertGreaterThan(wokenByNeighbour, 10)
        XCTAssertFalse(world.isAwake(rider))
    }

    func testStepSkipsIslandsAtRest() {
        let world = P3World()
        world.watchdog.enabled = false
        ground(world)
        let resting = (0..<40).map { box(world, Float($0) * 2 - 40, 0.5) }
        for _ in 0..<120 { world.step(1 / 60) }
        XCTAssertTrue(world.isSleeping)
        let moving = box(world, 60, 0.5)
        world.step(1 / 60)
        for body in resting { world.islandParent[body] = -7 }
        world.setLinearVelocity(moving, V3(1, 0, 0))
        world.step(1 / 60)
        XCTAssertEqual((0..<world.awake.count).map { world.awake[$0] }, [moving])
        XCTAssertEqual(world.solvedContacts.count, 1)
        XCTAssertTrue(resting.allSatisfy { world.islandParent[$0] == -7 && !world.isAwake($0) })
    }
}
