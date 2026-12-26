import Foundation
import LoomWorkers
@testable import Loom2DCore

enum WorldCommand: UInt32 {
    case world = 0
    case body = 1
    case shape = 2
    case joint = 3
    case ground = 4
    case destroyBody = 5
    case destroyShapeOwner = 6
    case destroyJoint = 7
    case velocity = 8
    case angularVelocity = 9
    case transform = 10
    case impulse = 11
    case angularImpulse = 12
    case force = 13
    case torque = 14
    case wake = 15
    case sleep = 16
    case gravity = 17
    case target = 18
    case anchor = 19
    case motor = 20
    case step = 21
    case snapshot = 22
    case ray = 23
    case point = 24
    case region = 25
    case cast = 26
    case interpolate = 27
    case configure = 28
}

enum ScriptError: Error {
    case truncated
    case badRecord(Int)
    case badDefinition
}

struct Input {
    var words: ArraySlice<UInt32>
    var truncated = false

    mutating func u32() -> UInt32 {
        guard let next = words.popFirst() else {
            truncated = true
            return 0
        }
        return UInt32(littleEndian: next)
    }

    mutating func i32() -> Int32 { Int32(bitPattern: u32()) }
    mutating func f32() -> Float { Float(bitPattern: u32()) }
    mutating func bool() -> Bool { u32() != 0 }
    mutating func v2() -> V2 { V2(f32(), f32()) }

    mutating func reference(_ ids: [Int32]) -> Int32 {
        let handle = i32()
        return ids.indices.contains(Int(handle)) ? ids[Int(handle)] : handle
    }

    mutating func settings() -> P2WorldDef {
        var d = P2WorldDef(gravity: v2())
        d.contactHertz = f32()
        d.contactDampingRatio = f32()
        d.jointHertz = f32()
        d.jointDampingRatio = f32()
        d.contactPushMaxVelocity = f32()
        d.restitutionThreshold = f32()
        d.maxLinearSpeed = f32()
        d.sleepThreshold = f32()
        d.timeToSleep = f32()
        d.maxBodies = Int(i32())
        d.workers = Int(i32())
        d.enableSleep = bool()
        d.enableContinuous = bool()
        return d
    }

    mutating func body() throws -> P2BodyDef {
        guard let raw = UInt8(exactly: u32()), let kind = P2BodyType(rawValue: raw) else {
            throw ScriptError.badDefinition
        }
        var d = P2BodyDef(type: kind, position: v2(), angle: f32())
        d.linearVelocity = v2()
        d.angularVelocity = f32()
        d.linearDamping = f32()
        d.angularDamping = f32()
        d.gravityScale = f32()
        d.bullet = bool()
        d.fixedRotation = bool()
        d.awake = bool()
        d.sleepEnabled = bool()
        d.userData = i32()
        return d
    }

    mutating func shape() -> P2ShapeDef {
        var d = P2ShapeDef(density: f32(), friction: f32(), restitution: f32())
        d.rollingResistance = f32()
        d.sensor = bool()
        d.oneWay = bool()
        d.events = bool()
        d.categoryBits = u32()
        d.maskBits = u32()
        d.userData = i32()
        return d
    }

    mutating func geometry() throws -> P2Geometry {
        let kind = u32(), radius = f32()
        switch kind {
        case 0: return .circle(center: v2(), radius: radius)
        case 1: return .capsule(v2(), v2(), radius: radius)
        case 2: return .box(halfWidth: f32(), halfHeight: f32(), center: v2(), angle: f32(), radius: radius)
        case 3:
            let count = Int(u32())
            guard count <= words.count / 2 else { throw ScriptError.truncated }
            return .polygon((0..<count).map { _ in v2() }, radius: radius)
        case 4: return .segment(v2(), v2())
        default: throw ScriptError.badDefinition
        }
    }

    mutating func joint(_ bodies: [Int32]) throws -> P2JointDef {
        guard let raw = UInt8(exactly: u32()), let kind = P2JointType(rawValue: raw) else {
            throw ScriptError.badDefinition
        }
        var d = P2JointDef(type: kind, bodyA: reference(bodies), bodyB: reference(bodies))
        d.localAnchorA = v2()
        d.localAnchorB = v2()
        d.referenceAngle = f32()
        d.collideConnected = bool()
        d.length = f32()
        d.minLength = f32()
        d.maxLength = f32()
        d.enableSpring = bool()
        d.hertz = f32()
        d.dampingRatio = f32()
        d.enableLimit = bool()
        d.lower = f32()
        d.upper = f32()
        d.enableMotor = bool()
        d.motorSpeed = f32()
        d.maxMotorTorque = f32()
        d.maxForce = f32()
        d.maxTorque = f32()
        d.target = v2()
        d.linearOffset = v2()
        d.angularOffset = f32()
        d.linearHertz = f32()
        d.angularHertz = f32()
        d.localAxisA = v2()
        return d
    }
}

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
