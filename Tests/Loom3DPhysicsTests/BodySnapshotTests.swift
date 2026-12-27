import XCTest
import LoomSIMD
@testable import Loom3DPhysics

final class BodySnapshotTests: XCTestCase {
    private final class Pair {
        let direct = P3World(), fresh = P3World()

        func run<T>(_ command: (P3World) -> T) -> T {
            _ = command(fresh)
            return command(direct)
        }

        func read(_ values: (P3World) -> [Float]) -> (direct: [UInt32], fresh: [UInt32]) {
            fresh.profiling = false
            return (values(direct).map(\.bitPattern), values(fresh).map(\.bitPattern))
        }
    }

    private func play(seed: UInt64, steps: Int) -> String? {
        var random = P3Scenes.Random(seed)
        func pick(_ count: Int) -> Int { min(count - 1, Int(random.range(0, Float(count)))) }
        func vector(_ limit: Float) -> V3 { V3(random.range(-limit, limit), random.range(-limit, limit), random.range(-limit, limit)) }
        let pair = Pair()
        _ = pair.run { P3Scenes.ground($0, halfSize: 30) }
        var bodies = pair.run { P3Scenes.mixed($0, count: 40) }, joints: [Int32] = []
        for index in 0..<8 {
            bodies.append(pair.run { world in
                let body = world.createBody(P3BodyDef(type: .kinematic, position: V3(Float(index) - 4, 1, 0)))
                world.addShape(body, .box(halfExtents: V3(0.6, 0.2, 0.6)), P3ShapeDef(enableEvents: true))
                return body
            })
        }
        for step in 0..<steps {
            for _ in 0..<60 {
                let body = bodies[pick(bodies.count)], command = pick(16)
                switch command {
                case 0: let v = pick(3) == 0 ? V3.zero : vector(4); pair.run { $0.setLinearVelocity(body, v) }
                case 1: let v = vector(4); pair.run { $0.setAngularVelocity(body, v) }
                case 2: let v = vector(2), at = pick(2) == 0 ? nil : vector(0.3); pair.run { $0.applyLinearImpulse(body, v, at: at) }
                case 3: let v = vector(1); pair.run { $0.applyAngularImpulse(body, v) }
                case 4: let v = vector(20); pair.run { $0.applyForce(body, v) }
                case 5: let v = vector(5); pair.run { $0.applyTorque(body, v) }
                case 6: pair.run { $0.wake(body) }
                case 7: pair.run { $0.sleep(body) }
                case 8 where joints.count < 60:
                    var joint = P3JointDef(type: pick(2) == 0 ? .ball : .hinge, bodyA: body, bodyB: bodies[pick(bodies.count)])
                    joint.worldAnchor = vector(3)
                    let made = pair.run { $0.createJoint(joint) }
                    if made >= 0 { joints.append(made) }
                case 9 where !joints.isEmpty && pick(3) == 0:
                    let joint = joints.remove(at: pick(joints.count))
                    pair.run { $0.destroyJoint(joint) }
                case 10 where pick(8) == 0:
                    let position = vector(3) + V3(0, 5, 0)
                    pair.run { $0.setTransform(body, position: position, rotation: Quat(ix: 0, iy: 0, iz: 0, r: 1)) }
                case 11 where bodies.count > 20 && pick(10) == 0:
                    let gone = bodies.remove(at: pick(bodies.count))
                    pair.run { $0.destroyBody(gone) }
                case 12 where pick(6) == 0:
                    let position = vector(3) + V3(0, 5, 0)
                    bodies.append(pair.run { world in
                        let ball = world.createBody(P3BodyDef(type: .dynamic, position: position))
                        world.addShape(ball, .sphere(radius: 0.4))
                        return ball
                    })
                case 13:
                    let from = vector(6)
                    pair.run { _ = $0.rayCastClosest(from: from, to: from + V3(0, -8, 0)) }
                default: break
                }
                for _ in 0..<pick(5) {
                    let other = bodies[pick(bodies.count)], kind = pick(10)
                    let joint = joints.isEmpty ? nil : joints[pick(joints.count)]
                    let answer = pair.read { world in
                        switch kind {
                        case 0: let p = world.position(other), q = world.rotation(other); return [p.x, p.y, p.z, q.real]
                        case 1: let v = world.linearVelocity(other); return [v.x, v.y, v.z]
                        case 2: let v = world.angularVelocity(other); return [v.x, v.y, v.z]
                        case 3: return [world.isAwake(other) ? 1 : 0]
                        case 4: return [Float(world.awakeBodyCount), world.isSleeping ? 1 : 0]
                        case 5: return [Float(world.jointCount), Float(world.bodyCount), Float(world.contactCount)]
                        case 6: return [world.mass(other), world.center(other).y]
                        case 7: return joint.map { [world.jointImpulse($0), world.hingeAngle($0)] } ?? []
                        case 8: return world.beginContactEvents.flatMap { [Float($0.bodyA), Float($0.bodyB), $0.speed] }
                        default:
                            var touching: [Float] = []
                            world.visitTouching(other) { body, point, _, impulse in touching += [Float(body), point.x, impulse] }
                            return touching
                        }
                    }
                    if answer.direct != answer.fresh { return "seed \(seed), step \(step), command \(command), read \(kind), body \(other)" }
                }
            }
            pair.run { $0.step(1 / 60) }
        }
        return nil
    }

    func testReadsAfterCommandsMatchAFreshSnapshot() {
        for seed in 1...8 as ClosedRange<UInt64> {
            XCTAssertNil(play(seed: seed, steps: 30))
        }
    }

    private func box(_ world: P3World, _ position: V3, type: P3BodyType = .dynamic) -> Int32 {
        let body = world.createBody(P3BodyDef(type: type, position: position))
        world.addShape(body, .box(halfExtents: V3(0.5, 0.5, 0.5)), P3ShapeDef(enableEvents: true))
        return body
    }

    private func joint(_ type: P3JointType, _ a: Int32, _ b: Int32, at anchor: V3) -> P3JointDef {
        var joint = P3JointDef(type: type, bodyA: a, bodyB: b)
        joint.worldAnchor = anchor
        return joint
    }

    private func sleepingWorld(_ build: (P3World) -> [Int32]) -> (world: P3World, bodies: [Int32]) {
        let world = P3World()
        let floor = world.createBody(P3BodyDef(type: .static, position: V3(0, -0.5, 0)))
        world.addShape(floor, .box(halfExtents: V3(30, 0.5, 30)))
        let bodies = build(world)
        for _ in 0..<600 where !world.isSleeping { world.step(1 / 60) }
        XCTAssertTrue(world.isSleeping)
        return (world, bodies)
    }

    func testAStepRefreshesABodyWokenByAnother() {
        let (world, bodies) = sleepingWorld { [box($0, V3(0, 0.5, 0)), box($0, V3(3, 0.5, 0))] }
        let resting = world.position(bodies[1])
        world.setLinearVelocity(bodies[0], V3(12, 0, 0))
        XCTAssertFalse(world.isAwake(bodies[1]))
        for _ in 0..<60 where !world.isAwake(bodies[1]) { world.step(1 / 60) }
        XCTAssertTrue(world.isAwake(bodies[1]))
        for _ in 0..<10 { world.step(1 / 60) }
        XCTAssertGreaterThan(world.position(bodies[1]).x, resting.x + 0.1)
    }

    func testAStepRefreshesABodyBehindAJoint() {
        let (world, bodies) = sleepingWorld { [box($0, V3(0, 0.5, 0)), box($0, V3(1.5, 0.5, 0))] }
        XCTAssertGreaterThanOrEqual(world.createJoint(joint(.fixed, bodies[0], bodies[1], at: V3(0.75, 0.5, 0))), 0)
        XCTAssertTrue(world.isAwake(bodies[1]))
        world.step(1 / 60)
        let before = world.position(bodies[1])
        for _ in 0..<20 {
            world.applyLinearImpulse(bodies[0], V3(0, 0, 2) * world.mass(bodies[0]))
            world.step(1 / 60)
        }
        XCTAssertGreaterThan(world.position(bodies[1]).z, before.z + 0.1)
        XCTAssertGreaterThan(world.linearVelocity(bodies[1]).z, 0.1)
    }

    func testAPlatformWakesItsRiderBeforeTheStep() {
        let (world, bodies) = sleepingWorld { [box($0, V3(0, 0.5, 0), type: .kinematic), box($0, V3(0, 1.5, 0))] }
        XCTAssertFalse(world.isAwake(bodies[1]))
        world.setLinearVelocity(bodies[0], V3(1, 0, 0))
        XCTAssertTrue(world.isAwake(bodies[1]))
    }

    func testASleepingWorldReportsAHitAfterAPushAndAQuery() {
        let world = P3World()
        let floor = box(world, .zero, type: .static), crate = box(world, V3(0, 1, 0))
        world.sleep(crate)
        world.step(1 / 60)
        XCTAssertTrue(world.beginContactEvents.isEmpty)
        XCTAssertTrue(world.isSleeping)
        world.applyLinearImpulse(crate, V3(0, -1, 0))
        XCTAssertNotNil(world.rayCastClosest(from: V3(0, 5, 0), to: V3(0, -5, 0)))
        world.step(1 / 60)
        XCTAssertEqual(world.beginContactEvents.map { Set([$0.bodyA, $0.bodyB]) }, [Set([floor, crate])])
    }

    func testAContactIsAskedAloneAfterAPush() throws {
        let world = P3World()
        let floor = box(world, .zero, type: .static), crate = box(world, V3(0, 1.05, 0))
        for _ in 0..<60 where world.beginContactEvents.isEmpty { world.step(1 / 60) }
        let hit = try XCTUnwrap(world.beginContactEvents.first)
        XCTAssertEqual(Set([hit.bodyA, hit.bodyB]), Set([floor, crate]))
        let impulse = world.contactImpulse(hit), asked = world.snapshotCount
        world.applyForce(crate, V3(1, 0, 0))
        XCTAssertEqual(world.contactImpulse(hit), impulse)
        XCTAssertEqual(world.snapshotCount, asked)
    }

    func testJointsCountWithoutASnapshotForEach() {
        let world = P3World()
        let bodies = (0..<100).map { box(world, V3(Float($0) * 1.5, 3, 0)) }
        XCTAssertEqual(world.jointCount, 0)
        let asked = world.snapshotCount
        for index in 1..<bodies.count {
            let anchor = (world.position(bodies[index - 1]) + world.position(bodies[index])) / 2
            world.createJoint(joint(.ball, bodies[index - 1], bodies[index], at: anchor))
            XCTAssertEqual(world.jointCount, index)
        }
        XCTAssertEqual(world.snapshotCount, asked)
        XCTAssertLessThan(world.createJoint(P3JointDef(type: .ball, bodyA: bodies[0], bodyB: bodies[0])), 0)
        XCTAssertEqual(world.jointCount, bodies.count - 1)
        world.step(1 / 60)
        XCTAssertEqual(world.jointCount, bodies.count - 1)
    }
}
