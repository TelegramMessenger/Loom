import Foundation
import LoomCore
import LoomSIMD

enum P2Letters {
    static let category: UInt32 = 0x2000_0000
    static let snapSeconds: Double = 0.12
    static let timeout: Double = 6.0
    static let catchBand: CGFloat = 1
    static let minSettleAge: Double = 0.25
    static let settleDistance: CGFloat = 1
    static let settleAngle: Float = .pi / 180
    static let settleSpeed: Float = 25
    static let settleSpin: Float = 30 * .pi / 180

    struct Spring: Equatable {
        var hertz: Float
        var damping: Float
        var catchAfter: Double
        var gravityScale: Float
    }

    struct Config: Equatable {
        var spring: Spring
        var collide: Bool
        var density: Float
        var friction: Float
        var restitution: Float
        var linearDamping: Float
        var angularDamping: Float

        init(_ r: LoomRecord) {
            let hertz = P2Spec.float(r["hertz"], 5, 0.5...30)
            let damping = P2Spec.float(r["damping"], 0.55, 0...10)
            let gravityScale = P2Spec.float(r["gravityScale"], 1, -100...100)
            let catchAfter = Double(P2Spec.float(r["catchAfter"], 1.2, 0...10))
            spring = Spring(hertz: hertz, damping: damping, catchAfter: catchAfter, gravityScale: gravityScale)
            collide = r["collide"]?.isTruthy ?? false
            density = P2Spec.float(r["density"], 1, 0.001...1000)
            friction = P2Spec.float(r["friction"], 0.6, 0...10)
            restitution = P2Spec.float(r["restitution"], 0, 0...1.5)
            linearDamping = P2Spec.float(r["linearDamping"], 0, 0...1000)
            angularDamping = P2Spec.float(r["angularDamping"], 0.05, 0...1000)
        }

        var bodyDef: P2BodyDef {
            var bd = P2BodyDef(type: .dynamic)
            bd.gravityScale = spring.gravityScale
            bd.linearDamping = linearDamping
            bd.angularDamping = angularDamping
            return bd
        }

        var shapeDef: P2ShapeDef {
            var sd = P2ShapeDef()
            sd.density = density
            sd.friction = friction
            sd.restitution = restitution
            sd.events = false
            sd.categoryBits = category
            sd.maskBits = collide ? ~category : 0
            return sd
        }
    }

    struct Pose: Equatable {
        var dx: CGFloat
        var dy: CGFloat
        var angle: CGFloat
    }

    enum SnapStep: Equatable {
        case active(CGFloat)
        case finished
    }

    struct Motion: Equatable {
        var allCaught = true
        var maxDistance: CGFloat = 0
        var maxAngle: Float = 0
        var maxSpeed: Float = 0
        var maxSpin: Float = 0

        mutating func record(caught: Bool, dx: CGFloat, dy: CGFloat, cos: Float, sin: Float, velocity: V2, angularVelocity: Float) {
            if !caught { allCaught = false }
            maxDistance = max(maxDistance, abs(dx), abs(dy))
            maxAngle = max(maxAngle, abs(atan2(sin, cos)))
            maxSpeed = max(maxSpeed, length(velocity))
            maxSpin = max(maxSpin, abs(angularVelocity))
        }

        func isStill(scale: Float) -> Bool {
            allCaught && maxDistance < settleDistance && maxAngle < settleAngle && maxSpeed * scale < settleSpeed && maxSpin < settleSpin
        }

        func shouldBeginSnap(age: Double, scale: Float) -> Bool {
            (isStill(scale: scale) && age > minSettleAge) || age > timeout
        }
    }

    static func canBegin(currentBodies: Int, letterCount: Int, maxBodies: Int) -> Bool {
        currentBodies + letterCount <= maxBodies
    }

    static func restCenter(for frame: CGRect, origin: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + frame.midX, y: origin.y + frame.midY)
    }

    static func boxGeometry(for frame: CGRect, scale: Float) -> P2Geometry {
        .box(halfWidth: max(Float(frame.width) / scale / 2, 0.001),
             halfHeight: max(Float(frame.height) / scale / 2, 0.001),
             center: .zero, angle: 0, radius: 0)
    }

    static func shouldCatch(velocityY: Float, y: CGFloat, restY: CGFloat, age: Double, catchAfter: Double) -> Bool {
        (velocityY >= 0 && y >= restY - catchBand) || age >= catchAfter
    }

    static func catchJoint(body: Int32, ground: Int32, rest: CGPoint, scale: Float, gravity: V2, spring: Spring) -> P2JointDef {
        let omega = 2 * Float.pi * spring.hertz
        let sag = gravity * spring.gravityScale / (omega * omega)
        var jd = P2JointDef(type: .weld, bodyA: ground, bodyB: body)
        jd.localAnchorA = V2(Float(rest.x), Float(rest.y)) / scale - sag
        jd.localAnchorB = .zero
        jd.referenceAngle = 0
        jd.linearHertz = spring.hertz
        jd.angularHertz = spring.hertz
        jd.dampingRatio = spring.damping
        return jd
    }

    static func snapStep(started: Double, clock: Double) -> SnapStep {
        let u = min(1, (clock - started) / snapSeconds)
        if u >= 1 { return .finished }
        return .active(CGFloat(pow(1 - u, 3)))
    }

    static func snapPose(_ from: Pose, left: CGFloat) -> Pose {
        Pose(dx: from.dx * left, dy: from.dy * left, angle: from.angle * left)
    }

    static func shouldEmitSettle(sleeping: Bool, wasAwake: Bool, hasHandler: Bool) -> Bool {
        sleeping && wasAwake && hasHandler
    }
}
