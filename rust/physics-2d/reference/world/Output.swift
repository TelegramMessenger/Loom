import Foundation
import LoomWorkers
@testable import Loom2DCore

struct Output {
    var words: [UInt32] = []

    mutating func u32(_ value: UInt32) { words.append(value.littleEndian) }
    mutating func i32(_ value: Int32) { u32(UInt32(bitPattern: value)) }
    mutating func count(_ value: Int) { u32(UInt32(value)) }
    mutating func bool(_ value: Bool) { u32(value ? 1 : 0) }
    mutating func f32(_ value: Float) { u32(value.isNaN ? 0x7fc0_0000 : value.bitPattern) }
    mutating func v2(_ value: V2) { f32(value.x); f32(value.y) }

    mutating func body(_ world: P2World, _ id: Int32) {
        i32(id)
        u32(UInt32(world.bodyType(id).rawValue))
        i32(world.userData(id))
        count(world.shapeCount(id))
        v2(world.position(id))
        f32(world.angle(id))
        v2(world.center(id))
        v2(world.linearVelocity(id))
        f32(world.angularVelocity(id))
        bool(world.isAwake(id))
        v2(world.transform(id).q)
        f32(world.mass(id))
        f32(world.inertia(id))
    }

    mutating func point(_ p: P2ManifoldPoint) {
        u32(UInt32(p.id))
        v2(p.anchorA)
        v2(p.anchorB)
        f32(p.separation)
        f32(p.normalImpulse)
        f32(p.tangentImpulse)
        f32(p.maxNormalImpulse)
    }

    mutating func contact(_ c: P2Contact) {
        i32(c.shapeA)
        i32(c.shapeB)
        i32(c.bodyA)
        i32(c.bodyB)
        u32(UInt32(c.flags))
        u32(UInt32(c.color))
        i32(c.manifold.count)
        v2(c.manifold.normal)
        point(c.manifold.p0)
        point(c.manifold.p1)
    }

    mutating func joint(_ world: P2World, _ id: Int32, _ kind: P2JointType) {
        let j = world.joints[id]
        i32(id)
        u32(UInt32(kind.rawValue))
        i32(j.bodyA)
        i32(j.bodyB)
        f32(world.jointImpulse(id))
        v2(world.jointReactionForce(id))
        v2(j.linearImpulse)
        f32(j.angularImpulse)
        f32(j.springImpulse)
        f32(j.motorImpulse)
        f32(j.lowerImpulse)
        f32(j.upperImpulse)
    }

    mutating func events(_ list: [P2ContactEvent], _ world: P2World) {
        count(list.count)
        for e in list {
            i32(e.shapeA)
            i32(e.shapeB)
            i32(e.bodyA)
            i32(e.bodyB)
            v2(e.point)
            f32(e.speed)
            f32(world.contactImpulse(e))
        }
    }

    mutating func snapshot(_ world: P2World) {
        count(world.bodyCount)
        count(world.awakeBodyCount)
        count(world.contactCount)
        count(world.jointCount)
        count(world.stepCount)
        bool(world.isSleeping)
        let stats = world.solverStats
        count(stats.touching)
        count(stats.onePoint)
        count(stats.bundles)
        count(stats.bundleLanes)
        for i in 0..<world.sims.count where world.isValid(Int32(i)) {
            body(world, Int32(i))
        }
        for i in 0..<world.contactCount {
            contact(world.contacts[i])
        }
        for i in 0..<world.joints.count {
            if let kind = world.jointType(Int32(i)) {
                joint(world, Int32(i), kind)
            }
        }
        events(world.contactBeginEvents, world)
        events(world.contactEndEvents, world)
        events(world.sensorBeginEventsList, world)
        events(world.sensorEndEventsList, world)
        let start = words.count
        u32(0)
        world.visitContactImpulses { a, b, impulse in
            i32(a)
            i32(b)
            f32(impulse)
        }
        words[start] = UInt32((words.count - start - 1) / 3).littleEndian
    }
}
