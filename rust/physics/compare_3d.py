import argparse
import os
import struct
import subprocess
import sys
from pathlib import Path

from swift_sources import swift_sources

DEFAULT_SWIFTC = "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
DEFAULT_SDK = "/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"

SWIFT_DRIVER = r"""import Foundation
import LoomSIMD
import Loom3DPhysics

let DT: Float = Float(1.0) / Float(60.0)
let SUBSTEPS = 4
let identityQuat = Quat(ix: 0, iy: 0, iz: 0, r: 1)

@inline(__always)
func fmtHex(_ v: Float) -> String {
    let s = String(v.bitPattern, radix: 16, uppercase: false)
    return s.count < 8 ? String(repeating: "0", count: 8 - s.count) + s : s
}

@inline(__always)
func fmtV3Sp(_ v: V3) -> String {
    "\(fmtHex(v.x)) \(fmtHex(v.y)) \(fmtHex(v.z))"
}

@inline(__always)
func fmtQSp(_ q: Quat) -> String {
    let v = q.vector
    return "\(fmtHex(v.x)) \(fmtHex(v.y)) \(fmtHex(v.z)) \(fmtHex(v.w))"
}

@inline(__always)
func normV3(_ v: V3) -> V3 {
    let l = simd_length(v)
    return l < Float(1e-12) ? V3(0, 0, 0) : v / l
}

func makeQuat(_ angle: Float, _ ax: Float, _ ay: Float, _ az: Float) -> Quat {
    let axis = normV3(V3(ax, ay, az))
    return Quat(angle: angle, axis: axis)
}

func newWorld() -> P3World {
    let w = P3World()
    w.def.workers = 1
    w.watchdog.enabled = false
    return w
}

var outBuf = ""
outBuf.reserveCapacity(1_500_000)

func flushOut() {
    if !outBuf.isEmpty {
        FileHandle.standardOutput.write(Data(outBuf.utf8))
        outBuf.removeAll(keepingCapacity: true)
    }
}

func writeSceneInit(_ name: String, _ w: P3World, _ tracked: [Int32]) {
    outBuf += "SCENE \(name)\n"
    outBuf += "INIT bodies=\(w.bodyCount) joints=\(w.jointCount) tracked=\(tracked.count)\n"
}

func appendEvent(_ kind: String, _ e: P3ContactEvent, _ impulse: Float?) {
    outBuf += "EV \(kind) \(e.shapeA) \(e.shapeB) \(e.bodyA) \(e.bodyB) "
    outBuf += fmtV3Sp(e.point)
    outBuf += " "
    outBuf += fmtV3Sp(e.normal)
    outBuf += " "
    outBuf += fmtHex(e.speed)
    if let imp = impulse {
        outBuf += " "
        outBuf += fmtHex(imp)
    }
    outBuf += "\n"
}

func writeStepState(_ step: Int, _ w: P3World, _ tracked: [Int32], _ emitEvents: Bool) {
    outBuf += "STEP \(step) awake=\(w.awakeBodyCount) sleeping=\(w.isSleeping ? 1 : 0) contacts=\(w.contactCount) touching=\(w.touchingContactCount) begin=\(w.beginContactEvents.count) end=\(w.endContactEvents.count) sbegin=\(w.sensorBeginEventsList.count) send=\(w.sensorEndEventsList.count)\n"
    for b in tracked {
        outBuf += "B \(b) \(w.isAwake(b) ? 1 : 0) "
        outBuf += fmtV3Sp(w.position(b))
        outBuf += " "
        outBuf += fmtQSp(w.rotation(b))
        outBuf += " "
        outBuf += fmtV3Sp(w.linearVelocity(b))
        outBuf += " "
        outBuf += fmtV3Sp(w.angularVelocity(b))
        outBuf += "\n"
    }
    if emitEvents {
        for e in w.beginContactEvents {
            appendEvent("B", e, w.contactImpulse(e))
        }
        for e in w.endContactEvents {
            appendEvent("E", e, nil)
        }
        for e in w.sensorBeginEventsList {
            appendEvent("SB", e, nil)
        }
        for e in w.sensorEndEventsList {
            appendEvent("SE", e, nil)
        }
    }
    if outBuf.utf8.count > 262_144 {
        flushOut()
    }
}

func runPrelude() {
    let quats: [(String, Quat)] = [
        ("qz", makeQuat(0.35, 0.0, 0.0, 1.0)),
        ("q3a", makeQuat(0.55, 1.0, 2.0, 1.0)),
        ("q3b", makeQuat(-0.4, 0.0, 1.0, 2.0)),
        ("qrot", makeQuat(0.42, 0.3, -0.5, 0.8)),
    ]
    for (name, q) in quats {
        outBuf += "QUAT \(name) \(fmtQSp(q))\n"
    }
}

func runMixed() {
    let w = newWorld()
    P3Scenes.ground(w, halfSize: 30.0)
    P3Scenes.walls(w, half: 13.0, height: 6.0)
    let bodies = P3Scenes.mixed(w, count: 64, seed: 7, area: 12.0)
    writeSceneInit("mixed_boxes_spheres_capsules_hulls", w, bodies)
    for step in 1...120 {
        w.step(DT, substeps: SUBSTEPS)
        writeStepState(step, w, bodies, false)
    }
}

func runHeightfieldMixed() {
    let w = newWorld()
    _ = P3Scenes.heightfieldGround(w, cells: 24, size: 30.0)
    P3Scenes.walls(w, half: 12.0, height: 6.0)
    let bodies = P3Scenes.mixed(w, count: 48, seed: 13, area: 12.0)
    writeSceneInit("heightfield_mixed", w, bodies)
    for step in 1...120 {
        w.step(DT, substeps: SUBSTEPS)
        writeStepState(step, w, bodies, false)
    }
}

func runTowerSleep() {
    let w = newWorld()
    P3Scenes.ground(w, halfSize: 50.0)
    let bodies = P3Scenes.tower(w, height: 8, half: 0.5, x: 0.0)
    writeSceneInit("tower_sleep", w, bodies)
    for step in 1...240 {
        if step == 160 {
            w.applyLinearImpulse(bodies[7], V3(0.25, 0.0, 0.125), at: nil)
        }
        w.step(DT, substeps: SUBSTEPS)
        writeStepState(step, w, bodies, false)
    }
}

func runPyramid() {
    let w = newWorld()
    P3Scenes.ground(w, halfSize: 50.0)
    let bodies = P3Scenes.pyramid(w, rows: 6, half: 0.5)
    writeSceneInit("pyramid", w, bodies)
    for step in 1...180 {
        w.step(DT, substeps: SUBSTEPS)
        writeStepState(step, w, bodies, false)
    }
}

func runJointsAllTypes() {
    let w = newWorld()
    P3Scenes.ground(w, halfSize: 50.0)
    var tracked: [Int32] = []
    var joints: [(Int32, P3JointType)] = []

    let a0 = w.createBody(P3BodyDef(type: .static, position: V3(-8.0, 6.0, 0.0)))
    let b0 = w.createBody(P3BodyDef(type: .dynamic, position: V3(-8.0, 6.0, 1.0)))
    w.addShape(b0, .box(halfExtents: V3(0.3, 0.3, 0.3)))
    var j0 = P3JointDef(type: .ball, bodyA: a0, bodyB: b0)
    j0.worldAnchor = V3(-8.0, 6.0, 0.5)
    joints.append((w.createJoint(j0), .ball))

    let b0b = w.createBody(P3BodyDef(type: .dynamic, position: V3(-8.0, 6.0, 2.0)))
    w.addShape(b0b, .sphere(radius: 0.3))
    var j0b = P3JointDef(type: .ball, bodyA: b0, bodyB: b0b)
    j0b.worldAnchor = V3(-8.0, 6.0, 1.5)
    joints.append((w.createJoint(j0b), .ball))
    tracked.append(b0)
    tracked.append(b0b)

    let a1 = w.createBody(P3BodyDef(type: .static, position: V3(-4.0, 6.0, 0.0)))
    let b1 = w.createBody(P3BodyDef(type: .dynamic, position: V3(-4.0, 5.2, 0.0)))
    w.addShape(b1, .box(halfExtents: V3(0.2, 0.8, 0.2)))
    var j1 = P3JointDef(type: .hinge, bodyA: a1, bodyB: b1)
    j1.worldAnchor = V3(-4.0, 6.0, 0.0)
    j1.worldAxis = V3(0.0, 0.0, 1.0)
    j1.enableLimit = true
    j1.lower = -0.8
    j1.upper = 0.9
    j1.enableMotor = true
    j1.motorSpeed = 2.0
    j1.maxMotorForce = 15.0
    let jHinge = w.createJoint(j1)
    joints.append((jHinge, .hinge))
    tracked.append(b1)

    let a2 = w.createBody(P3BodyDef(type: .static, position: V3(0.0, 6.0, 0.0)))
    let b2 = w.createBody(P3BodyDef(type: .dynamic, position: V3(0.0, 6.0, 0.0)))
    w.addShape(b2, .box(halfExtents: V3(0.35, 0.35, 0.35)))
    var j2 = P3JointDef(type: .slider, bodyA: a2, bodyB: b2)
    j2.worldAnchor = V3(0.0, 6.0, 0.0)
    j2.worldAxis = V3(1.0, 0.0, 0.0)
    j2.enableLimit = true
    j2.lower = -1.2
    j2.upper = 1.5
    j2.enableMotor = true
    j2.motorSpeed = 1.5
    j2.maxMotorForce = 20.0
    let jSlider = w.createJoint(j2)
    joints.append((jSlider, .slider))
    tracked.append(b2)

    let a3 = w.createBody(P3BodyDef(type: .static, position: V3(4.0, 6.0, 0.0)))
    let b3 = w.createBody(P3BodyDef(type: .dynamic, position: V3(4.8, 6.0, 0.0)))
    w.addShape(b3, .box(halfExtents: V3(0.4, 0.25, 0.25)))
    var j3 = P3JointDef(type: .fixed, bodyA: a3, bodyB: b3)
    j3.worldAnchor = V3(4.4, 6.0, 0.0)
    joints.append((w.createJoint(j3), .fixed))

    let b3b = w.createBody(P3BodyDef(type: .dynamic, position: V3(5.6, 6.0, 0.0)))
    w.addShape(b3b, .capsule(halfHeight: 0.2, radius: 0.2))
    var j3b = P3JointDef(type: .fixed, bodyA: b3, bodyB: b3b)
    j3b.worldAnchor = V3(5.2, 6.0, 0.0)
    joints.append((w.createJoint(j3b), .fixed))
    tracked.append(b3)
    tracked.append(b3b)

    let a4 = w.createBody(P3BodyDef(type: .static, position: V3(8.0, 6.0, 0.0)))
    let b4 = w.createBody(P3BodyDef(type: .dynamic, position: V3(8.5, 4.2, 0.2)))
    w.addShape(b4, .sphere(radius: 0.35))
    var j4 = P3JointDef(type: .distance, bodyA: a4, bodyB: b4)
    j4.worldAnchor = V3(8.0, 6.0, 0.0)
    j4.worldAnchorB = V3(8.5, 4.2, 0.2)
    j4.length = 1.5
    j4.enableSpring = true
    j4.hertz = 3.0
    j4.dampingRatio = 0.25
    joints.append((w.createJoint(j4), .distance))
    tracked.append(b4)

    let a5 = w.createBody(P3BodyDef(type: .static, position: V3(12.0, 6.0, 0.0)))
    let b5 = w.createBody(P3BodyDef(type: .dynamic, position: V3(12.0, 5.0, 0.0)))
    w.addShape(b5, .capsule(halfHeight: 0.25, radius: 0.25))
    var j5 = P3JointDef(type: .wheel, bodyA: a5, bodyB: b5)
    j5.worldAnchor = V3(12.0, 5.0, 0.0)
    j5.worldAxis = V3(0.0, 1.0, 0.0)
    j5.enableLimit = true
    j5.lower = -0.5
    j5.upper = 0.5
    j5.enableSpring = true
    j5.hertz = 4.0
    j5.dampingRatio = 0.5
    j5.enableMotor = true
    j5.motorSpeed = 3.0
    j5.maxMotorForce = 10.0
    joints.append((w.createJoint(j5), .wheel))
    tracked.append(b5)

    writeSceneInit("joints_all_types", w, tracked)
    for step in 1...120 {
        if step == 60 {
            w.setMotorSpeed(jHinge, -2.5)
            w.setMotorSpeed(jSlider, -2.0)
        }
        w.step(DT, substeps: SUBSTEPS)
        writeStepState(step, w, tracked, false)
        for (jid, jtype) in joints {
            let metric: Float
            switch jtype {
            case .hinge: metric = w.hingeAngle(jid)
            case .slider: metric = w.sliderTranslation(jid)
            default: metric = 0.0
            }
            let imp = w.jointImpulse(jid)
            outBuf += "JM \(jid) \(fmtHex(metric)) \(fmtHex(imp))\n"
        }
        if outBuf.utf8.count > 262_144 { flushOut() }
    }
}

func troughMesh() -> P3Geometry {
    let vertices: [V3] = [
        V3(-6.0, 3.0, -5.0),
        V3(-2.0, 0.0, -5.0),
        V3(2.0, 0.0, -5.0),
        V3(6.0, 3.0, -5.0),
        V3(-6.0, 3.0, 0.0),
        V3(-2.0, 0.0, 0.0),
        V3(2.0, 0.0, 0.0),
        V3(6.0, 3.0, 0.0),
        V3(-6.0, 3.0, 5.0),
        V3(-2.0, 0.0, 5.0),
        V3(2.0, 0.0, 5.0),
        V3(6.0, 3.0, 5.0),
    ]
    var indices: [Int32] = []
    for r in Int32(0)..<Int32(2) {
        for c in Int32(0)..<Int32(3) {
            let i0 = r * 4 + c
            let i1 = i0 + 1
            let i2 = i0 + 4
            let i3 = i2 + 1
            indices.append(contentsOf: [i0, i2, i1, i1, i2, i3])
        }
    }
    return .mesh(vertices: vertices, indices: indices)
}

func runCompoundsAndMesh() {
    let w = newWorld()
    let meshBody = w.createBody(P3BodyDef(type: .static))
    w.addShape(meshBody, troughMesh())

    var tracked: [Int32] = []
    var rng = P3Scenes.Random(99)

    for k in 0..<8 {
        let px: Float = Float(-3.0) + Float(k) * Float(0.85)
        let py: Float = Float(3.2) + Float(k) * Float(0.65)
        let pz: Float = k % 2 == 0 ? Float(-1.2) : Float(1.2)
        let q = makeQuat(Float(0.35) * Float(k + 1), 0.3, 1.0, -0.4)
        let b = w.createBody(P3BodyDef(type: .dynamic, position: V3(px, py, pz), rotation: q))
        switch k % 4 {
        case 0:
            var s1 = P3ShapeDef()
            s1.position = V3(-0.35, 0.0, 0.0)
            var s2 = P3ShapeDef()
            s2.position = V3(0.2, 0.35, 0.0)
            s2.rotation = makeQuat(0.4, 0.0, 0.0, 1.0)
            _ = w.addShapes(b, [
                (.box(halfExtents: V3(0.45, 0.15, 0.2)), s1),
                (.box(halfExtents: V3(0.15, 0.4, 0.2)), s2),
            ])
        case 1:
            var s1 = P3ShapeDef(density: 1.2, friction: 0.5, restitution: 0.2)
            s1.position = V3(-0.55, 0.0, 0.0)
            var s2 = P3ShapeDef(density: 1.2, friction: 0.5, restitution: 0.2)
            s2.position = V3(0.55, 0.0, 0.0)
            var s3 = P3ShapeDef(density: 0.8, friction: 0.6, restitution: 0.1)
            s3.rotation = makeQuat(1.5707964, 0.0, 0.0, 1.0)
            w.addShape(b, .sphere(radius: 0.25), s1)
            w.addShape(b, .sphere(radius: 0.25), s2)
            w.addShape(b, .capsule(halfHeight: 0.4, radius: 0.12), s3)
        case 2:
            let pts = P3Scenes.hullPoints(&rng, radius: 0.42)
            var s1 = P3ShapeDef()
            s1.position = V3(0.0, -0.25, 0.0)
            var s2 = P3ShapeDef()
            s2.position = V3(0.0, 0.3, 0.0)
            w.addShape(b, .box(halfExtents: V3(0.35, 0.18, 0.35)), s1)
            w.addShape(b, .hull(points: pts), s2)
        default:
            var s1 = P3ShapeDef(density: 1.5, friction: 0.7, restitution: 0.1)
            s1.position = V3(0.0, 0.0, 0.0)
            var s2 = P3ShapeDef(density: 0.8, friction: 0.4, restitution: 0.3)
            s2.position = V3(0.0, 0.45, 0.0)
            var s3 = P3ShapeDef(density: 1.0, friction: 0.5, restitution: 0.0)
            s3.position = V3(0.35, -0.1, 0.2)
            s3.rotation = makeQuat(0.6, 1.0, 0.0, 0.5)
            w.addShape(b, .box(halfExtents: V3(0.28, 0.22, 0.28)), s1)
            w.addShape(b, .sphere(radius: 0.22), s2)
            w.addShape(b, .capsule(halfHeight: 0.22, radius: 0.14), s3)
        }
        tracked.append(b)
    }

    writeSceneInit("compounds_and_mesh", w, tracked)
    for step in 1...120 {
        w.step(DT, substeps: SUBSTEPS)
        writeStepState(step, w, tracked, false)
    }
}

func runCcdSweepAndKinematic() {
    let w = newWorld()
    P3Scenes.ground(w, halfSize: 50.0)

    let wall = w.createBody(P3BodyDef(type: .static, position: V3(4.0, 2.0, 0.0)))
    w.addShape(wall, .box(halfExtents: V3(0.05, 2.0, 4.0)))

    var tracked: [Int32] = []

    var bd0 = P3BodyDef(type: .dynamic, position: V3(-4.0, 1.5, -1.0))
    bd0.bullet = true
    bd0.linearVelocity = V3(80.0, 0.0, 0.0)
    let b0 = w.createBody(bd0)
    w.addShape(b0, .sphere(radius: 0.2), P3ShapeDef(density: 2.0, friction: 0.4, restitution: 0.5))
    tracked.append(b0)

    var bd1 = P3BodyDef(type: .dynamic, position: V3(-4.0, 1.5, 0.0))
    bd1.bullet = true
    bd1.linearVelocity = V3(95.0, 2.0, 0.0)
    bd1.angularVelocity = V3(0.0, 5.0, 3.0)
    let b1 = w.createBody(bd1)
    w.addShape(b1, .box(halfExtents: V3(0.2, 0.2, 0.2)), P3ShapeDef(density: 2.0, friction: 0.5, restitution: 0.3))
    tracked.append(b1)

    var bd2 = P3BodyDef(type: .dynamic, position: V3(-4.0, 1.5, 1.0))
    bd2.bullet = true
    bd2.linearVelocity = V3(70.0, 1.0, -2.0)
    let b2 = w.createBody(bd2)
    w.addShape(b2, .capsule(halfHeight: 0.2, radius: 0.15), P3ShapeDef(density: 2.0, friction: 0.4, restitution: 0.4))
    tracked.append(b2)

    let kin = w.createBody(P3BodyDef(type: .kinematic, position: V3(-5.0, 0.6, -5.0)))
    w.addShape(kin, .box(halfExtents: V3(0.4, 0.6, 1.8)))
    tracked.append(kin)

    for i in 0..<4 {
        let bx: Float = Float(-2.5) + Float(i) * Float(1.1)
        let bz: Float = Float(-5.6) + Float(i) * Float(0.4)
        let b = w.createBody(P3BodyDef(type: .dynamic, position: V3(bx, 0.5, bz)))
        if i % 2 == 0 {
            w.addShape(b, .box(halfExtents: V3(0.4, 0.5, 0.4)))
        } else {
            w.addShape(b, .sphere(radius: 0.45))
        }
        tracked.append(b)
    }

    writeSceneInit("ccd_sweep_and_kinematic", w, tracked)
    for step in 1...120 {
        if step == 1 {
            w.setLinearVelocity(kin, V3(3.5, 0.0, 0.0))
            w.setAngularVelocity(kin, V3(0.0, 0.4, 0.0))
        } else if step == 41 {
            w.setLinearVelocity(kin, V3(-2.5, 0.0, 1.0))
            w.setAngularVelocity(kin, V3(0.0, -0.5, 0.0))
        } else if step == 81 {
            w.setLinearVelocity(kin, .zero)
            w.setAngularVelocity(kin, .zero)
        }
        w.step(DT, substeps: SUBSTEPS)
        writeStepState(step, w, tracked, false)
    }
}

func runSensorsAndEvents() {
    let w = newWorld()

    let g = w.createBody(P3BodyDef(type: .static, position: V3(0.0, -1.0, 0.0)))
    w.addShape(g, .box(halfExtents: V3(20.0, 1.0, 20.0)), P3ShapeDef(density: 1.0, friction: 0.6, restitution: 0.0, isSensor: false, enableEvents: true))

    let sb1 = w.createBody(P3BodyDef(type: .static, position: V3(0.0, 2.5, 0.0)))
    w.addShape(sb1, .box(halfExtents: V3(3.0, 0.5, 3.0)), P3ShapeDef(density: 1.0, friction: 0.6, restitution: 0.0, isSensor: true, enableEvents: true))

    let sb2 = w.createBody(P3BodyDef(type: .static, position: V3(0.5, 0.8, 0.0)))
    w.addShape(sb2, .sphere(radius: 1.2), P3ShapeDef(density: 1.0, friction: 0.6, restitution: 0.0, isSensor: true, enableEvents: true))

    var tracked: [Int32] = []
    for i in 0..<6 {
        var bd = P3BodyDef(
            type: .dynamic,
            position: V3(Float(-1.0) + Float(i) * Float(0.45), Float(3.6) + Float(i) * Float(0.55), Float(-0.3) + Float(i) * Float(0.12)),
            rotation: makeQuat(Float(0.2) * Float(i), 1.0, 0.5, 0.2)
        )
        bd.linearVelocity = V3(Float(0.4) - Float(i) * Float(0.15), -0.5, 0.1)
        let b = w.createBody(bd)
        let sd = P3ShapeDef(density: 1.0, friction: 0.5, restitution: 0.45, isSensor: false, enableEvents: true)
        switch i % 3 {
        case 0: w.addShape(b, .box(halfExtents: V3(0.3, 0.3, 0.3)), sd)
        case 1: w.addShape(b, .sphere(radius: 0.32), sd)
        default: w.addShape(b, .capsule(halfHeight: 0.22, radius: 0.18), sd)
        }
        tracked.append(b)
    }

    writeSceneInit("sensors_and_events", w, tracked)
    for step in 1...120 {
        w.step(DT, substeps: SUBSTEPS)
        writeStepState(step, w, tracked, true)
        w.visitContactImpulses { ba, bb, imp in
            outBuf += "CI \(ba) \(bb) \(fmtHex(imp))\n"
        }
        for b in tracked {
            w.visitTouching(b) { other, n, pt, imp in
                outBuf += "TC \(b) \(other) \(fmtV3Sp(n)) \(fmtV3Sp(pt)) \(fmtHex(imp))\n"
            }
        }
        if outBuf.utf8.count > 262_144 { flushOut() }
    }
}

func runQueries() {
    let w = newWorld()
    _ = P3Scenes.heightfieldGround(w, cells: 16, size: 20.0)

    let meshB = w.createBody(P3BodyDef(type: .static, position: V3(0.0, 1.5, -5.0)))
    var meshSd = P3ShapeDef()
    meshSd.category = 2
    w.addShape(meshB, troughMesh(), meshSd)

    let sBox = w.createBody(P3BodyDef(type: .static, position: V3(-4.0, 2.0, 2.0), rotation: makeQuat(0.4, 0.0, 1.0, 0.0)))
    w.addShape(sBox, .box(halfExtents: V3(0.8, 0.6, 0.7)))

    let sSph = w.createBody(P3BodyDef(type: .static, position: V3(-1.5, 2.2, 2.5)))
    var sd2 = P3ShapeDef()
    sd2.category = 2
    w.addShape(sSph, .sphere(radius: 0.75), sd2)

    let sCap = w.createBody(P3BodyDef(type: .static, position: V3(1.5, 2.2, 2.5), rotation: makeQuat(0.5, 0.0, 0.0, 1.0)))
    var sd4 = P3ShapeDef()
    sd4.category = 4
    w.addShape(sCap, .capsule(halfHeight: 0.6, radius: 0.35), sd4)

    var rng = P3Scenes.Random(321)
    let sHull = w.createBody(P3BodyDef(type: .static, position: V3(4.2, 2.2, 2.2), rotation: makeQuat(-0.35, 1.0, 0.4, 0.2)))
    w.addShape(sHull, .hull(points: P3Scenes.hullPoints(&rng, radius: 0.8)))

    let sensorB = w.createBody(P3BodyDef(type: .static, position: V3(0.0, 2.0, 2.5)))
    w.addShape(sensorB, .box(halfExtents: V3(3.0, 1.0, 1.0)), P3ShapeDef(density: 1.0, friction: 0.6, restitution: 0.0, isSensor: true, enableEvents: false))

    var tracked: [Int32] = []
    let dynSpecs: [(V3, UInt32)] = [
        (V3(-2.0, 5.0, 0.0), 1),
        (V3(0.0, 5.5, 0.5), 2),
        (V3(2.0, 5.2, 0.2), 4),
        (V3(0.5, 4.8, -1.5), 1),
    ]
    for (i, (pos, cat)) in dynSpecs.enumerated() {
        let b = w.createBody(P3BodyDef(type: .dynamic, position: pos, rotation: makeQuat(Float(0.25) * Float(i + 1), 0.5, 1.0, 0.3)))
        var sd = P3ShapeDef()
        sd.category = cat
        switch i {
        case 0: w.addShape(b, .box(halfExtents: V3(0.45, 0.45, 0.45)), sd)
        case 1: w.addShape(b, .sphere(radius: 0.45), sd)
        case 2: w.addShape(b, .capsule(halfHeight: 0.35, radius: 0.25), sd)
        default: w.addShape(b, .hull(points: P3Scenes.hullPoints(&rng, radius: 0.5)), sd)
        }
        tracked.append(b)
    }

    let rays: [(V3, V3, UInt32)] = [
        (V3(-4.0, 6.0, 2.0), V3(-4.0, -2.0, 2.0), UInt32.max),
        (V3(-1.5, 6.0, 2.5), V3(-1.5, -2.0, 2.5), UInt32.max),
        (V3(1.5, 6.0, 2.5), V3(1.5, -2.0, 2.5), UInt32.max),
        (V3(4.2, 6.0, 2.2), V3(4.2, -2.0, 2.2), UInt32.max),
        (V3(0.0, 6.0, -5.0), V3(0.0, -2.0, -5.0), UInt32.max),
        (V3(0.0, 5.0, 6.0), V3(0.0, -3.0, 6.0), UInt32.max),
        (V3(-6.0, 2.2, 2.5), V3(6.0, 2.2, 2.5), 2),
        (V3(-6.0, 2.2, 2.5), V3(6.0, 2.2, 2.5), 4),
        (V3(0.0, 12.0, 0.0), V3(10.0, 12.0, 0.0), UInt32.max),
        (V3(-2.0, 6.5, 0.0), V3(-2.0, -2.0, 0.0), UInt32.max),
    ]

    let overlaps: [(P3QueryShape, P3Transform, UInt32)] = [
        (.sphere(radius: 2.2), P3Transform(p: V3(0.0, 2.2, 2.5), q: identityQuat), UInt32.max),
        (.box(halfExtents: V3(2.5, 1.2, 1.5)), P3Transform(p: V3(-2.0, 2.0, 2.0), q: makeQuat(0.3, 0.0, 1.0, 0.0)), UInt32.max),
        (.capsule(halfHeight: 1.5, radius: 0.8), P3Transform(p: V3(2.0, 2.0, 2.0), q: makeQuat(0.7, 1.0, 0.0, 0.0)), UInt32.max),
        (.sphere(radius: 4.0), P3Transform(p: V3(0.0, 2.0, 2.0), q: identityQuat), 2),
        (.box(halfExtents: V3(2.0, 2.0, 2.0)), P3Transform(p: V3(0.0, 1.0, -5.0), q: identityQuat), UInt32.max),
        (.sphere(radius: 0.5), P3Transform(p: V3(0.0, 20.0, 0.0), q: identityQuat), UInt32.max),
    ]

    let casts: [(P3QueryShape, P3Transform, V3, UInt32)] = [
        (.sphere(radius: 0.4), P3Transform(p: V3(-4.0, 5.5, 2.0), q: identityQuat), V3(0.0, -7.0, 0.0), UInt32.max),
        (.box(halfExtents: V3(0.35, 0.35, 0.35)), P3Transform(p: V3(4.2, 5.5, 2.2), q: makeQuat(0.2, 1.0, 0.0, 0.0)), V3(0.0, -7.0, 0.0), UInt32.max),
        (.capsule(halfHeight: 0.3, radius: 0.25), P3Transform(p: V3(0.0, 5.5, -5.0), q: identityQuat), V3(0.0, -7.0, 0.0), UInt32.max),
        (.sphere(radius: 0.35), P3Transform(p: V3(0.0, 4.0, 6.0), q: identityQuat), V3(0.0, -6.0, 0.0), UInt32.max),
        (.sphere(radius: 0.3), P3Transform(p: V3(-5.0, 2.2, 2.5), q: identityQuat), V3(10.0, 0.0, 0.0), 4),
        (.box(halfExtents: V3(0.3, 0.3, 0.3)), P3Transform(p: V3(0.0, 15.0, 0.0), q: identityQuat), V3(5.0, 0.0, 0.0), UInt32.max),
    ]

    writeSceneInit("queries", w, tracked)
    var ovlRes: [Int32] = []
    for step in 1...30 {
        w.step(DT, substeps: SUBSTEPS)
        writeStepState(step, w, tracked, false)
        for (idx, (from, to, mask)) in rays.enumerated() {
            if let hit = w.rayCastClosest(from: from, to: to, mask: mask) {
                outBuf += "RAY \(idx) hit \(hit.shape) \(hit.body) \(fmtHex(hit.fraction)) \(fmtV3Sp(hit.point)) \(fmtV3Sp(hit.normal))\n"
            } else {
                outBuf += "RAY \(idx) miss\n"
            }
        }
        for (idx, (shape, xf, mask)) in overlaps.enumerated() {
            w.overlap(shape, at: xf, mask: mask, &ovlRes)
            let listStr = ovlRes.isEmpty ? "-" : ovlRes.map(String.init).joined(separator: ",")
            outBuf += "OVL \(idx) \(ovlRes.count) \(listStr)\n"
        }
        for (idx, (shape, xf, trans, mask)) in casts.enumerated() {
            if let hit = w.shapeCast(shape, from: xf, translation: trans, mask: mask) {
                outBuf += "SC \(idx) hit \(hit.shape) \(hit.body) \(fmtHex(hit.fraction)) \(fmtV3Sp(hit.point)) \(fmtV3Sp(hit.normal))\n"
            } else {
                outBuf += "SC \(idx) miss\n"
            }
        }
        if outBuf.utf8.count > 262_144 { flushOut() }
    }
}

runPrelude()
runMixed()
runHeightfieldMixed()
runTowerSleep()
runPyramid()
runJointsAllTypes()
runCompoundsAndMesh()
runCcdSweepAndKinematic()
runSensorsAndEvents()
runQueries()
flushOut()
"""


def hex_to_f32(h: str) -> float:
    return struct.unpack(">f", bytes.fromhex(h))[0]


def ulp_diff(h1: str, h2: str) -> int:
    u1 = int(h1, 16)
    u2 = int(h2, 16)
    i1 = -(u1 & 0x7FFFFFFF) if (u1 & 0x80000000) else u1
    i2 = -(u2 & 0x7FFFFFFF) if (u2 & 0x80000000) else u2
    return abs(i1 - i2)


def build_swift(
    swiftc: str,
    sources: Path,
    out: Path,
    modcache: Path,
    env: dict[str, str],
    portable_simd: bool,
    opt: str,
) -> Path:
    build_dir = out / ("swift-portable" if portable_simd else "swift-apple")
    build_dir.mkdir(parents=True, exist_ok=True)
    sdk = os.environ.get("SDKROOT")
    if not sdk and Path(DEFAULT_SDK).exists():
        sdk = DEFAULT_SDK
    sdk_flags = ["-sdk", sdk] if sdk else []
    common = [
        swiftc,
        *sdk_flags,
        opt,
        "-whole-module-optimization",
        "-j",
        "6",
        "-module-cache-path",
        str(modcache),
        "-package-name",
        "Loom",
    ]

    atomics_dir = build_dir / "Loom2DAtomics"
    atomics_dir.mkdir(parents=True, exist_ok=True)
    atomics_hdr = (sources / "Loom2DAtomics" / "include" / "Loom2DAtomics.h").resolve()
    (atomics_dir / "module.modulemap").write_text(
        f'module Loom2DAtomics {{\n    header "{atomics_hdr}"\n    export *\n}}\n'
    )

    portable_srcs = sorted((sources / "LoomPortableSIMD").glob("*.swift"))
    portable_obj = build_dir / "LoomPortableSIMD.o"
    portable_mod = build_dir / "LoomPortableSIMD.swiftmodule"
    subprocess.run(
        [
            *common,
            "-parse-as-library",
            "-emit-object",
            "-emit-module",
            "-module-name",
            "LoomPortableSIMD",
            "-emit-module-path",
            str(portable_mod),
            *[str(p) for p in portable_srcs],
            "-o",
            str(portable_obj),
        ],
        check=True,
        cwd=build_dir,
        env=env,
    )

    if portable_simd:
        shim = build_dir / "LoomSIMDShim.swift"
        shim.write_text("@_exported import LoomPortableSIMD\n")
        simd_srcs = [shim, sources / "LoomSIMD" / "FusedProduct.swift"]
    else:
        simd_srcs = sorted((sources / "LoomSIMD").glob("*.swift"))
    simd_obj = build_dir / "LoomSIMD.o"
    simd_mod = build_dir / "LoomSIMD.swiftmodule"
    subprocess.run(
        [
            *common,
            "-I",
            str(build_dir),
            "-parse-as-library",
            "-emit-object",
            "-emit-module",
            "-module-name",
            "LoomSIMD",
            "-emit-module-path",
            str(simd_mod),
            *[str(p) for p in simd_srcs],
            "-o",
            str(simd_obj),
        ],
        check=True,
        cwd=build_dir,
        env=env,
    )

    workers_srcs = sorted((sources / "LoomWorkers").glob("*.swift"))
    workers_obj = build_dir / "LoomWorkers.o"
    workers_mod = build_dir / "LoomWorkers.swiftmodule"
    subprocess.run(
        [
            *common,
            "-I",
            str(build_dir),
            "-I",
            str(atomics_dir),
            "-parse-as-library",
            "-emit-object",
            "-emit-module",
            "-module-name",
            "LoomWorkers",
            "-emit-module-path",
            str(workers_mod),
            *[str(p) for p in workers_srcs],
            "-o",
            str(workers_obj),
        ],
        check=True,
        cwd=build_dir,
        env=env,
    )

    phys_srcs = sorted((sources / "Loom3DPhysics").glob("*.swift"))
    phys_obj = build_dir / "Loom3DPhysics.o"
    phys_mod = build_dir / "Loom3DPhysics.swiftmodule"
    subprocess.run(
        [
            *common,
            "-I",
            str(build_dir),
            "-I",
            str(atomics_dir),
            "-parse-as-library",
            "-emit-object",
            "-emit-module",
            "-module-name",
            "Loom3DPhysics",
            "-emit-module-path",
            str(phys_mod),
            *[str(p) for p in phys_srcs],
            "-o",
            str(phys_obj),
        ],
        check=True,
        cwd=build_dir,
        env=env,
    )

    driver = build_dir / "main.swift"
    driver.write_text(SWIFT_DRIVER)
    exe = build_dir / "swift-3d"
    subprocess.run(
        [
            *common,
            "-I",
            str(build_dir),
            "-I",
            str(atomics_dir),
            str(driver),
            str(phys_obj),
            str(workers_obj),
            str(simd_obj),
            str(portable_obj),
            "-o",
            str(exe),
        ],
        check=True,
        cwd=build_dir,
        env=env,
    )
    return exe


def build_rust(crate: Path, out: Path, env: dict[str, str], opt_level: str) -> Path:
    rust_dir = out / "rust"
    rust_dir.mkdir(parents=True, exist_ok=True)
    rlib = rust_dir / "libloom_physics.rlib"
    exe = rust_dir / "compare_3d"
    opt_flags = ["-C", f"opt-level={opt_level}"]
    subprocess.run(
        [
            "rustc",
            "--edition",
            "2024",
            "--crate-type",
            "lib",
            "--crate-name",
            "loom_physics",
            *opt_flags,
            str(crate / "src" / "lib.rs"),
            "-o",
            str(rlib),
        ],
        check=True,
        env=env,
    )
    subprocess.run(
        [
            "rustc",
            "--edition",
            "2024",
            "--crate-name",
            "compare_3d",
            *opt_flags,
            "--extern",
            f"loom_physics={rlib}",
            str(crate / "examples" / "compare_3d.rs"),
            "-o",
            str(exe),
        ],
        check=True,
        env=env,
    )
    return exe


def split_by_scene(lines: list[str]) -> tuple[list[str], dict[str, list[str]]]:
    prelude: list[str] = []
    scenes: dict[str, list[str]] = {}
    cur_name: str | None = None
    for line in lines:
        if line.startswith("SCENE "):
            cur_name = line.split()[1]
            scenes[cur_name] = [line]
        elif cur_name is None:
            prelude.append(line)
        else:
            scenes[cur_name].append(line)
    return prelude, scenes


def split_steps(scene_lines: list[str]) -> tuple[list[str], list[tuple[int, list[str]]]]:
    header: list[str] = []
    steps: list[tuple[int, list[str]]] = []
    cur_step: int | None = None
    cur_lines: list[str] = []
    for line in scene_lines:
        if line.startswith("STEP "):
            if cur_step is not None:
                steps.append((cur_step, cur_lines))
            cur_step = int(line.split()[1])
            cur_lines = [line]
        elif cur_step is None:
            header.append(line)
        else:
            cur_lines.append(line)
    if cur_step is not None:
        steps.append((cur_step, cur_lines))
    return header, steps


def compare_outputs(label: str, swift_lines: list[str], rust_lines: list[str]) -> tuple[bool, dict]:
    s_pre, s_scenes = split_by_scene(swift_lines)
    r_pre, r_scenes = split_by_scene(rust_lines)

    prelude_diffs = []
    total_floats = 0
    matched_floats = 0
    total_steps = 0
    exact_steps = 0
    scene_stats: dict[str, dict] = {}

    def record_float(st: dict | None, step: int, h_s: str, h_r: str, desc: str) -> bool:
        nonlocal total_floats, matched_floats
        total_floats += 1
        if st is not None:
            st["floats"] += 1
        if h_s == h_r:
            matched_floats += 1
            if st is not None:
                st["matched_floats"] += 1
            return True
        u = ulp_diff(h_s, h_r)
        if st is not None:
            if u > st["max_ulp"]:
                st["max_ulp"] = u
            if st["first_diff"] is None:
                st["first_diff"] = (step, desc, h_s, hex_to_f32(h_s), h_r, hex_to_f32(h_r), u)
        else:
            prelude_diffs.append((desc, h_s, hex_to_f32(h_s), h_r, hex_to_f32(h_r), u))
        return False

    for sl, rl in zip(s_pre, r_pre):
        if sl.startswith("QUAT "):
            sp = sl.split()
            rp = rl.split()
            for comp, cname in enumerate(("x", "y", "z", "w")):
                record_float(None, 0, sp[2 + comp], rp[2 + comp], f"QUAT {sp[1]}.{cname}")

    body_fields = ("px", "py", "pz", "qx", "qy", "qz", "qw", "vx", "vy", "vz", "wx", "wy", "wz")
    ev_fields = ("px", "py", "pz", "nx", "ny", "nz", "speed", "impulse")
    tc_fields = ("nx", "ny", "nz", "px", "py", "pz", "impulse")
    hit_fields = ("frac", "px", "py", "pz", "nx", "ny", "nz")

    for name in s_scenes:
        st = {
            "steps": 0,
            "exact_steps": 0,
            "floats": 0,
            "matched_floats": 0,
            "max_ulp": 0,
            "events": 0,
            "slept": False,
            "queries": 0,
            "first_diff": None,
        }
        scene_stats[name] = st
        if name not in r_scenes:
            st["first_diff"] = (0, "SCENE", name, 0.0, "<missing>", 0.0, -1)
            continue

        s_hdr, s_steps = split_steps(s_scenes[name])
        r_hdr, r_steps = split_steps(r_scenes[name])
        for sl, rl in zip(s_hdr, r_hdr):
            if sl != rl and st["first_diff"] is None:
                st["first_diff"] = (0, "INIT", sl, 0.0, rl, 0.0, -1)

        if len(s_steps) != len(r_steps) and st["first_diff"] is None:
            st["first_diff"] = (0, "step_count", str(len(s_steps)), 0.0, str(len(r_steps)), 0.0, -1)

        for (step, s_st_lines), (_, r_st_lines) in zip(s_steps, r_steps):
            total_steps += 1
            st["steps"] += 1
            step_had_diff = False

            s_head = s_st_lines[0].split()
            r_head = r_st_lines[0].split()
            sp = dict(tok.split("=", 1) for tok in s_head[2:])
            rp = dict(tok.split("=", 1) for tok in r_head[2:])
            if sp["sleeping"] == "1":
                st["slept"] = True
            st["events"] += int(sp["begin"]) + int(sp["end"]) + int(sp["sbegin"]) + int(sp["send"])
            for k in ("awake", "sleeping", "contacts", "touching", "begin", "end", "sbegin", "send"):
                if sp[k] != rp[k]:
                    step_had_diff = True
                    if st["first_diff"] is None:
                        st["first_diff"] = (step, f"STEP.{k}", sp[k], 0.0, rp[k], 0.0, -1)

            def group_lines(lines_in: list[str]) -> dict[str, list[str]]:
                g: dict[str, list[str]] = {}
                for ln in lines_in[1:]:
                    tag = ln.split(" ", 1)[0]
                    g.setdefault(tag, []).append(ln)
                return g

            sg = group_lines(s_st_lines)
            rg = group_lines(r_st_lines)
            all_tags = list(dict.fromkeys([*sg.keys(), *rg.keys()]))
            for tag in all_tags:
                slist = sg.get(tag, [])
                rlist = rg.get(tag, [])
                if len(slist) != len(rlist):
                    step_had_diff = True
                    if st["first_diff"] is None:
                        st["first_diff"] = (step, f"{tag}.count", str(len(slist)), 0.0, str(len(rlist)), 0.0, -1)
                for lidx, (sl, rl) in enumerate(zip(slist, rlist)):
                    stok = sl.split()
                    rtok = rl.split()
                    if tag == "B":
                        bid = stok[1]
                        if stok[1] != rtok[1] or stok[2] != rtok[2]:
                            step_had_diff = True
                            if st["first_diff"] is None:
                                st["first_diff"] = (
                                    step,
                                    f"B[{bid}].awake",
                                    f"{stok[1]}:{stok[2]}",
                                    0.0,
                                    f"{rtok[1]}:{rtok[2]}",
                                    0.0,
                                    -1,
                                )
                        for ci, cname in enumerate(body_fields):
                            if not record_float(st, step, stok[3 + ci], rtok[3 + ci], f"B[{bid}].{cname}"):
                                step_had_diff = True
                    elif tag == "EV":
                        if stok[1:6] != rtok[1:6]:
                            step_had_diff = True
                            if st["first_diff"] is None:
                                st["first_diff"] = (
                                    step,
                                    f"EV[{lidx}].meta",
                                    " ".join(stok[1:6]),
                                    0.0,
                                    " ".join(rtok[1:6]),
                                    0.0,
                                    -1,
                                )
                        else:
                            nfloat = min(len(stok), len(rtok)) - 6
                            for ci in range(nfloat):
                                if not record_float(st, step, stok[6 + ci], rtok[6 + ci], f"EV[{lidx}].{ev_fields[ci]}"):
                                    step_had_diff = True
                    elif tag == "JM":
                        jid = stok[1]
                        for ci, cname in enumerate(("metric", "impulse")):
                            if not record_float(st, step, stok[2 + ci], rtok[2 + ci], f"JM[{jid}].{cname}"):
                                step_had_diff = True
                    elif tag == "CI":
                        if stok[1:3] != rtok[1:3]:
                            step_had_diff = True
                            if st["first_diff"] is None:
                                st["first_diff"] = (step, f"CI[{lidx}].bodies", " ".join(stok[1:3]), 0.0, " ".join(rtok[1:3]), 0.0, -1)
                        else:
                            if not record_float(st, step, stok[3], rtok[3], f"CI[{lidx}].impulse"):
                                step_had_diff = True
                    elif tag == "TC":
                        if stok[1:3] != rtok[1:3]:
                            step_had_diff = True
                            if st["first_diff"] is None:
                                st["first_diff"] = (step, f"TC[{lidx}].bodies", " ".join(stok[1:3]), 0.0, " ".join(rtok[1:3]), 0.0, -1)
                        else:
                            for ci, cname in enumerate(tc_fields):
                                if not record_float(st, step, stok[3 + ci], rtok[3 + ci], f"TC[{lidx}].{cname}"):
                                    step_had_diff = True
                    elif tag in ("RAY", "SC"):
                        st["queries"] += 1
                        qidx = stok[1]
                        if stok[2] != rtok[2]:
                            step_had_diff = True
                            if st["first_diff"] is None:
                                st["first_diff"] = (step, f"{tag}[{qidx}].hit", stok[2], 0.0, rtok[2], 0.0, -1)
                        elif stok[2] == "hit":
                            if stok[3:5] != rtok[3:5]:
                                step_had_diff = True
                                if st["first_diff"] is None:
                                    st["first_diff"] = (step, f"{tag}[{qidx}].id", " ".join(stok[3:5]), 0.0, " ".join(rtok[3:5]), 0.0, -1)
                            for ci, cname in enumerate(hit_fields):
                                if not record_float(st, step, stok[5 + ci], rtok[5 + ci], f"{tag}[{qidx}].{cname}"):
                                    step_had_diff = True
                    elif tag == "OVL":
                        st["queries"] += 1
                        if sl != rl:
                            step_had_diff = True
                            if st["first_diff"] is None:
                                st["first_diff"] = (step, f"OVL[{stok[1]}]", sl, 0.0, rl, 0.0, -1)
                    elif sl != rl:
                        step_had_diff = True
                        if st["first_diff"] is None:
                            st["first_diff"] = (step, f"{tag}[{lidx}]", sl, 0.0, rl, 0.0, -1)

            if not step_had_diff:
                exact_steps += 1
                st["exact_steps"] += 1

    print(f"=== Comparison: {label} ===")
    if prelude_diffs:
        print(f"Prelude QUAT diffs: {len(prelude_diffs)}")
        for desc, hs, fs, hr, fr, u in prelude_diffs:
            print(f"  {desc}: Swift={hs} ({fs!r}) vs Rust={hr} ({fr!r}) ulp={u}")
    else:
        print("Prelude QUATs: 16/16 floats bit-exact")

    all_exact = len(prelude_diffs) == 0
    for name, st in scene_stats.items():
        exact = st["first_diff"] is None and st["floats"] == st["matched_floats"]
        all_exact = all_exact and exact
        status = "BIT-EXACT" if exact else f"DIFF (max_ulp={st['max_ulp']})"
        print(
            f"  {name:35s} | steps {st['exact_steps']:3d}/{st['steps']:3d} | "
            f"floats {st['matched_floats']:7d}/{st['floats']:7d} | "
            f"slept={int(st['slept'])} events={st['events']:4d} queries={st['queries']:3d} | {status}"
        )
        if st["first_diff"] is not None:
            step, desc, hs, fs, hr, fr, u = st["first_diff"]
            if u >= 0:
                print(
                    f"    first diff @ step {step:3d} {desc}: "
                    f"Swift={hs} ({fs:.9g}) vs Rust={hr} ({fr:.9g}) [ulp={u}]"
                )
            else:
                print(f"    first diff @ step {step:3d} {desc}: Swift={hs!r} vs Rust={hr!r}")

    print(
        f"TOTAL [{label}]: scenes={len(scene_stats)}, "
        f"steps_exact={exact_steps}/{total_steps}, "
        f"floats_exact={matched_floats}/{total_floats}"
    )
    return all_exact, scene_stats


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Step-by-step bit-exact Swift-vs-Rust differential comparator for Loom3DPhysics."
    )
    parser.add_argument("out", type=Path, help="directory for build products and reference drivers")
    parser.add_argument(
        "--swift-tree",
        type=Path,
        help="Loom checkout that still has the Swift physics (default: the last commit with it, from git)",
    )
    parser.add_argument(
        "--portable-simd",
        action="store_true",
        help="also compare against Swift compiled with LoomPortableSIMD instead of Apple simd",
    )
    parser.add_argument("--swift-opt", default="-O", help="Swift optimization flag (default: -O)")
    parser.add_argument("--rust-opt", default="3", help="Rust opt-level (default: 3)")
    args = parser.parse_args()

    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    modcache = Path("/tmp/loom-modcache")
    modcache.mkdir(parents=True, exist_ok=True)

    crate = Path(__file__).resolve().parent
    sources = swift_sources(out, args.swift_tree)

    swiftc = os.environ.get("SWIFTC")
    if not swiftc:
        swiftc = DEFAULT_SWIFTC if Path(DEFAULT_SWIFTC).exists() else "swiftc"

    env = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(modcache))

    swift_apple = build_swift(swiftc, sources, out, modcache, env, False, args.swift_opt)
    rust_exe = build_rust(crate, out, env, args.rust_opt)

    rust_out = subprocess.run([str(rust_exe)], text=True, capture_output=True, check=True).stdout
    (out / "rust.txt").write_text(rust_out)
    rust_lines = rust_out.splitlines()

    apple_out = subprocess.run([str(swift_apple)], text=True, capture_output=True, check=True).stdout
    (out / "swift-apple.txt").write_text(apple_out)
    apple_lines = apple_out.splitlines()

    exact_apple, _ = compare_outputs("Swift(Apple simd) vs Rust", apple_lines, rust_lines)

    exact_portable = True
    if args.portable_simd:
        swift_portable = build_swift(swiftc, sources, out, modcache, env, True, args.swift_opt)
        portable_out = subprocess.run([str(swift_portable)], text=True, capture_output=True, check=True).stdout
        (out / "swift-portable.txt").write_text(portable_out)
        portable_lines = portable_out.splitlines()
        exact_portable, _ = compare_outputs("Swift(LoomPortableSIMD) vs Rust", portable_lines, rust_lines)
        compare_outputs("Swift(Apple simd) vs Swift(LoomPortableSIMD)", apple_lines, portable_lines)

    return 0 if (exact_apple and exact_portable) else 1


if __name__ == "__main__":
    sys.exit(main())
