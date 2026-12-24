import Foundation
import LoomCore
import LoomSIMD
import XCTest
@testable import Loom2D

final class LettersRulesTests: XCTestCase {
    func testConfigDefaultsAndBounds() {
        let defaults = P2Letters.Config(LoomRecord([:]))
        XCTAssertEqual(defaults.spring, P2Letters.Spring(hertz: 5, damping: 0.55, catchAfter: Double(Float(1.2)), gravityScale: 1))
        XCTAssertFalse(defaults.collide)
        XCTAssertEqual(defaults.density, 1)
        XCTAssertEqual(defaults.friction, 0.6)
        XCTAssertEqual(defaults.restitution, 0)
        XCTAssertEqual(defaults.linearDamping, 0)
        XCTAssertEqual(defaults.angularDamping, 0.05)

        let body = defaults.bodyDef
        XCTAssertEqual(body.type, .dynamic)
        XCTAssertEqual(body.gravityScale, 1)
        XCTAssertEqual(body.linearDamping, 0)
        XCTAssertEqual(body.angularDamping, 0.05)

        let shape = defaults.shapeDef
        XCTAssertEqual(shape.density, 1)
        XCTAssertEqual(shape.friction, 0.6)
        XCTAssertEqual(shape.restitution, 0)
        XCTAssertFalse(shape.events)
        XCTAssertEqual(shape.categoryBits, P2Letters.category)
        XCTAssertEqual(shape.maskBits, 0)

        let low = P2Letters.Config(LoomRecord([
            "hertz": .double(-5),
            "damping": .double(-1),
            "gravityScale": .double(-500),
            "catchAfter": .double(-2),
            "collide": .bool(true),
            "density": .double(0),
            "friction": .double(-1),
            "restitution": .double(-1),
            "linearDamping": .double(-1),
            "angularDamping": .double(-1),
        ]))
        XCTAssertEqual(low.spring, P2Letters.Spring(hertz: 0.5, damping: 0, catchAfter: 0, gravityScale: -100))
        XCTAssertTrue(low.collide)
        XCTAssertEqual(low.shapeDef.maskBits, ~P2Letters.category)
        XCTAssertEqual(low.density, 0.001)
        XCTAssertEqual(low.friction, 0)
        XCTAssertEqual(low.restitution, 0)
        XCTAssertEqual(low.linearDamping, 0)
        XCTAssertEqual(low.angularDamping, 0)

        let high = P2Letters.Config(LoomRecord([
            "hertz": .double(999),
            "damping": .double(999),
            "gravityScale": .double(999),
            "catchAfter": .double(999),
            "density": .double(9999),
            "friction": .double(999),
            "restitution": .double(999),
            "linearDamping": .double(9999),
            "angularDamping": .double(9999),
        ]))
        XCTAssertEqual(high.spring, P2Letters.Spring(hertz: 30, damping: 10, catchAfter: 10, gravityScale: 100))
        XCTAssertEqual(high.density, 1000)
        XCTAssertEqual(high.friction, 10)
        XCTAssertEqual(high.restitution, 1.5)
        XCTAssertEqual(high.linearDamping, 1000)
        XCTAssertEqual(high.angularDamping, 1000)
    }

    func testBeginGeometryAndRestCenter() {
        XCTAssertTrue(P2Letters.canBegin(currentBodies: 190, letterCount: 10, maxBodies: 200))
        XCTAssertFalse(P2Letters.canBegin(currentBodies: 191, letterCount: 10, maxBodies: 200))
        let frame = CGRect(x: 10, y: 20, width: 40, height: 100)
        XCTAssertEqual(P2Letters.restCenter(for: frame, origin: CGPoint(x: 5, y: 7)), CGPoint(x: 35, y: 77))
        let tiny = P2Letters.boxGeometry(for: CGRect(x: 0, y: 0, width: 0, height: 0), scale: 50)
        if case let .box(halfWidth, halfHeight, center, angle, radius) = tiny {
            XCTAssertEqual(halfWidth, 0.001)
            XCTAssertEqual(halfHeight, 0.001)
            XCTAssertEqual(center, .zero)
            XCTAssertEqual(angle, 0)
            XCTAssertEqual(radius, 0)
        } else {
            XCTFail("expected box geometry")
        }
    }

    func testCatchConditionsAndJointDefinition() {
        XCTAssertFalse(P2Letters.shouldCatch(velocityY: -10, y: 100, restY: 100, age: 0.5, catchAfter: 1.2))
        XCTAssertFalse(P2Letters.shouldCatch(velocityY: 0, y: 98.9, restY: 100, age: 0.5, catchAfter: 1.2))
        XCTAssertTrue(P2Letters.shouldCatch(velocityY: 0, y: 99, restY: 100, age: 0.5, catchAfter: 1.2))
        XCTAssertTrue(P2Letters.shouldCatch(velocityY: 5, y: 120, restY: 100, age: 0.1, catchAfter: 1.2))
        XCTAssertTrue(P2Letters.shouldCatch(velocityY: -50, y: 20, restY: 100, age: 1.2, catchAfter: 1.2))

        let spring = P2Letters.Spring(hertz: 5, damping: 0.55, catchAfter: 1.2, gravityScale: 1)
        let jd = P2Letters.catchJoint(body: 7, ground: 0, rest: CGPoint(x: 100, y: 200), scale: 50, gravity: V2(0, 30), spring: spring)
        let omega = 2 * Float.pi * spring.hertz
        let expectedSagY = Float(30) / (omega * omega)
        XCTAssertEqual(jd.type, .weld)
        XCTAssertEqual(jd.bodyA, 0)
        XCTAssertEqual(jd.bodyB, 7)
        XCTAssertEqual(jd.localAnchorA.x, 2, accuracy: 1e-5)
        XCTAssertEqual(jd.localAnchorA.y, 4 - expectedSagY, accuracy: 1e-5)
        XCTAssertEqual(jd.localAnchorB, .zero)
        XCTAssertEqual(jd.referenceAngle, 0)
        XCTAssertEqual(jd.linearHertz, 5)
        XCTAssertEqual(jd.angularHertz, 5)
        XCTAssertEqual(jd.dampingRatio, 0.55)
    }

    func testMotionTransitionsSnapAndFinish() {
        var moving = P2Letters.Motion()
        moving.record(caught: true, dx: 0.5, dy: -0.5, cos: 1, sin: 0, velocity: V2(0.1, 0), angularVelocity: 0.1)
        XCTAssertTrue(moving.isStill(scale: 50))
        XCTAssertFalse(moving.shouldBeginSnap(age: 0.25, scale: 50))
        XCTAssertTrue(moving.shouldBeginSnap(age: 0.26, scale: 50))

        var uncaught = P2Letters.Motion()
        uncaught.record(caught: false, dx: 0, dy: 0, cos: 1, sin: 0, velocity: .zero, angularVelocity: 0)
        XCTAssertFalse(uncaught.isStill(scale: 50))
        XCTAssertFalse(uncaught.shouldBeginSnap(age: 6.0, scale: 50))
        XCTAssertTrue(uncaught.shouldBeginSnap(age: 6.01, scale: 50))

        var tilted = P2Letters.Motion()
        tilted.record(caught: true, dx: 0, dy: 0, cos: cos(Float.pi / 90), sin: sin(Float.pi / 90), velocity: .zero, angularVelocity: 0)
        XCTAssertFalse(tilted.isStill(scale: 50))

        var fast = P2Letters.Motion()
        fast.record(caught: true, dx: 0, dy: 0, cos: 1, sin: 0, velocity: V2(0.5, 0), angularVelocity: 0)
        XCTAssertFalse(fast.isStill(scale: 50))

        var spinning = P2Letters.Motion()
        spinning.record(caught: true, dx: 0, dy: 0, cos: 1, sin: 0, velocity: .zero, angularVelocity: 30 * .pi / 180)
        XCTAssertFalse(spinning.isStill(scale: 50))

        let start = P2Letters.Pose(dx: 10, dy: -20, angle: 0.4)
        XCTAssertEqual(P2Letters.snapStep(started: 1.0, clock: 1.0), .active(1))
        if case let .active(left) = P2Letters.snapStep(started: 1.0, clock: 1.06) {
            XCTAssertEqual(left, 0.125, accuracy: 1e-6)
            let mid = P2Letters.snapPose(start, left: left)
            XCTAssertEqual(mid.dx, 1.25, accuracy: 1e-6)
            XCTAssertEqual(mid.dy, -2.5, accuracy: 1e-6)
            XCTAssertEqual(mid.angle, 0.05, accuracy: 1e-6)
        } else {
            XCTFail("expected active snap")
        }
        XCTAssertEqual(P2Letters.snapStep(started: 1.0, clock: 1.12), .finished)
        XCTAssertEqual(P2Letters.snapStep(started: 1.0, clock: 2.0), .finished)
    }

    func testSettleFiresOnceAfterWake() {
        var wasAwake = false
        var events = 0

        func step(sleeping: Bool, hasHandler: Bool = true) {
            if sleeping {
                if P2Letters.shouldEmitSettle(sleeping: sleeping, wasAwake: wasAwake, hasHandler: hasHandler) {
                    events += 1
                }
                wasAwake = false
            } else {
                wasAwake = true
            }
        }

        step(sleeping: true)
        XCTAssertEqual(events, 0)
        step(sleeping: false)
        step(sleeping: false)
        step(sleeping: true)
        XCTAssertEqual(events, 1)
        step(sleeping: true)
        XCTAssertEqual(events, 1)
        step(sleeping: false)
        step(sleeping: true, hasHandler: false)
        XCTAssertEqual(events, 1)
    }
}
