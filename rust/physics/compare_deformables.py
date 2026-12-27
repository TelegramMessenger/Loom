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
import LoomDeformables

let STEPS = 120

@inline(__always)
func fmtHex(_ v: Float) -> String {
    let s = String(v.bitPattern, radix: 16, uppercase: false)
    return s.count < 8 ? String(repeating: "0", count: 8 - s.count) + s : s
}

@inline(__always)
func fmtV3(_ v: SIMD3<Float>) -> String {
    "\(fmtHex(v.x)),\(fmtHex(v.y)),\(fmtHex(v.z))"
}

@inline(__always)
func fmtV3Spaces(_ v: SIMD3<Float>) -> String {
    "\(fmtHex(v.x)) \(fmtHex(v.y)) \(fmtHex(v.z))"
}

func makeQuat(_ angle: Float, _ ax: Float, _ ay: Float, _ az: Float) -> simd_quatf {
    let axis = simd_normalize(SIMD3<Float>(ax, ay, az))
    return simd_quatf(angle: angle, axis: axis)
}

func makeCollider(
    _ center: SIMD3<Float>,
    _ half: SIMD3<Float>,
    _ rotation: simd_quatf,
    _ rounded: Float,
    _ category: UInt32,
    _ mask: UInt32,
    _ oneWay: Bool,
    _ is3D: Bool
) -> ParticleCollider {
    ParticleCollider(
        center: center,
        half: half,
        rotation: rotation,
        rounded: rounded,
        category: category,
        mask: mask,
        oneWay: oneWay,
        is3D: is3D
    )
}

let identityQuat = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)

var outBuf = ""
outBuf.reserveCapacity(1_500_000)

func flushOut() {
    if !outBuf.isEmpty {
        FileHandle.standardOutput.write(Data(outBuf.utf8))
        outBuf.removeAll(keepingCapacity: true)
    }
}

func writeInit(_ name: String, _ body: ParticleBody) {
    outBuf += "SCENE \(name)\n"
    outBuf += "INIT radius=\(fmtHex(body.radius)) rest_measure=\(fmtHex(body.restMeasure)) n=\(body.positions.count) edges=\(body.edges.count) tris=\(body.triangles.count)\n"
}

func writeStep(
    _ step: Int,
    _ body: ParticleBody,
    _ grabOffset: SIMD3<Float>?,
    _ events: [(String, Bool)],
    _ rays: [(SIMD3<Float>, SIMD3<Float>)]
) {
    var intact = 0
    for e in body.edges where e.intact { intact += 1 }
    let activeTris = body.activeTriangles.count
    outBuf += "STEP \(step) sleeping=\(body.sleeping ? 1 : 0) torn=\(body.torn) intact=\(intact) atris=\(activeTris) grab="
    if let g = grabOffset {
        outBuf += fmtV3(g)
    } else {
        outBuf += "none"
    }
    outBuf += " events="
    if events.isEmpty {
        outBuf += "-"
    } else {
        for (idx, ev) in events.enumerated() {
            if idx > 0 { outBuf += ";" }
            outBuf += ev.1 ? "+" : "-"
            outBuf += ev.0
        }
    }
    for (rIdx, ray) in rays.enumerated() {
        outBuf += " ray\(rIdx)="
        if let hit = body.raycast(from: ray.0, to: ray.1) {
            outBuf += "\(fmtHex(hit.fraction)),\(fmtV3(hit.normal))"
        } else {
            outBuf += "none"
        }
    }
    outBuf += "\n"
    for i in 0..<body.positions.count {
        outBuf += "P \(i) \(fmtV3Spaces(body.positions[i])) \(fmtV3Spaces(body.previous[i]))\n"
    }
    if outBuf.utf8.count > 262_144 {
        flushOut()
    }
}

func runPrelude() {
    let quats: [(String, simd_quatf)] = [
        ("qz", makeQuat(0.35, 0.0, 0.0, 1.0)),
        ("q3a", makeQuat(0.55, 1.0, 2.0, 1.0)),
        ("q3b", makeQuat(-0.4, 0.0, 1.0, 2.0)),
        ("qrot", makeQuat(0.42, 0.3, -0.5, 0.8)),
    ]
    for (name, q) in quats {
        let v = q.vector
        outBuf += "QUAT \(name) \(fmtHex(v.x)) \(fmtHex(v.y)) \(fmtHex(v.z)) \(fmtHex(v.w))\n"
    }
}

func runSoft2D() {
    var body = ParticleBody(
        kind: .soft,
        center: SIMD3<Float>(0.0, 2.2, 0.0),
        size: SIMD3<Float>(1.2, 1.0, 0.2),
        count: 16,
        is3D: false,
        pressure: 1.15,
        compressibility: 0.002,
        minimumMeasure: 0.55,
        stiffness: 0.65,
        tearRatio: 0.0,
        damping: 2.5,
        pinned: false,
        velocity: SIMD3<Float>(0.4, -0.2, 0.0),
        seed: 1
    )

    var partner = ParticleBody(
        kind: .soft,
        center: SIMD3<Float>(0.55, 0.55, 0.0),
        size: SIMD3<Float>(0.85, 0.85, 0.2),
        count: 12,
        is3D: false,
        pressure: 1.05,
        damping: 3.0
    )

    let colliders: [ParticleCollider] = [
        makeCollider(SIMD3<Float>(0.0, -0.5, 0.0), SIMD3<Float>(4.0, 0.5, 1.0), identityQuat, 0.05, 1, .max, false, false),
        makeCollider(SIMD3<Float>(-0.8, 0.8, 0.0), SIMD3<Float>(1.1, 0.15, 0.6), makeQuat(0.35, 0.0, 0.0, 1.0), 0.08, 1, .max, false, false),
        makeCollider(SIMD3<Float>(0.3, 1.25, 0.0), SIMD3<Float>(1.2, 0.1, 0.6), identityQuat, 0.0, 1, .max, true, false),
        makeCollider(SIMD3<Float>(0.6, 0.45, 0.0), SIMD3<Float>(0.2, 0.2, 0.5), identityQuat, 0.12, 1, .max, false, false),
        makeCollider(SIMD3<Float>(2.2, 1.5, 0.0), SIMD3<Float>(0.2, 2.5, 1.0), identityQuat, 0.0, 1, .max, false, false),
    ]
    let obstacles = ParticleObstacles(colliders, radius: body.radius)
    let partnerObstacles = ParticleObstacles(colliders, radius: partner.radius)

    let sensors: [ParticleSensor] = [
        ParticleSensor(key: 10, name: "zone_upper", shape: makeCollider(SIMD3<Float>(0.0, 1.8, 0.0), SIMD3<Float>(2.0, 0.6, 1.0), identityQuat, 0.0, 1, .max, false, false)),
        ParticleSensor(key: 20, name: "zone_mid", shape: makeCollider(SIMD3<Float>(0.2, 0.9, 0.0), SIMD3<Float>(1.5, 0.5, 1.0), makeQuat(0.25, 0.0, 0.0, 1.0), 0.05, 1, .max, false, false)),
        ParticleSensor(key: 30, name: "zone_oneway", shape: makeCollider(SIMD3<Float>(0.3, 1.25, 0.0), SIMD3<Float>(1.2, 0.1, 0.6), identityQuat, 0.0, 1, .max, true, false)),
        ParticleSensor(key: 40, name: "zone_filtered", shape: makeCollider(.zero, SIMD3<Float>(10.0, 10.0, 10.0), identityQuat, 0.0, 4, 4, false, false)),
    ]
    var tracker = ParticleSensorTracker()
    let gravity = SIMD3<Float>(0.0, -9.81, 0.0)

    writeInit("soft_2d", body)
    for step in 1...STEPS {
        var grabOffset: SIMD3<Float>? = nil
        if step == 15 {
            grabOffset = body.beginGrab(at: SIMD3<Float>(0.2, 2.0, 0.0), reach: 2.0)
        } else if step >= 16 && step <= 35 {
            let t = Float(step - 15)
            body.updateGrab(SIMD3<Float>(Float(0.2) + Float(0.04) * t, Float(1.6) - Float(0.02) * t, 0.0))
        } else if step == 36 {
            body.updateGrab(nil)
        } else if step == 50 {
            body.kick(SIMD3<Float>(1.5, 2.5, 0.0), replacing: false)
        } else if step == 70 {
            body.move(by: SIMD3<Float>(-0.3, 0.4, 0.0))
        } else if step == 85 {
            let c = body.center
            body.rotate(by: makeQuat(0.4, 0.0, 0.0, 1.0), around: c)
        } else if step == 100 {
            body.kick(SIMD3<Float>(-0.5, 1.2, 0.0), replacing: true)
        }

        let surfaceList: [ParticleSurface] = ParticleSurface(partner).map { [$0] } ?? []
        let surfaces = ParticleSurfaces(surfaceList, radius: body.radius)
        body.step(
            gravity: gravity,
            acceleration: { pos, vel in
                SIMD3<Float>(Float(-0.35) * pos.y + Float(0.1) * vel.x, Float(0.25) * pos.x - Float(0.05) * vel.y, 0.0)
            },
            project: { pt, prev, _ in
                let p = obstacles.project(pt, previous: prev)
                return surfaces.project(p)
            }
        )
        let bodySurface: [ParticleSurface] = ParticleSurface(body).map { [$0] } ?? []
        let bodySurfaces = ParticleSurfaces(bodySurface, radius: partner.radius)
        partner.step(
            gravity: gravity,
            acceleration: { _, _ in .zero },
            project: { pt, prev, _ in
                let p = partnerObstacles.project(pt, previous: prev)
                return bodySurfaces.project(p)
            }
        )

        var events: [(String, Bool)] = []
        tracker.track(body, sensors: sensors) { name, entered in
            events.append((name, entered))
        }
        let c = body.center
        let rays: [(SIMD3<Float>, SIMD3<Float>)] = [
            (SIMD3<Float>(c.x - Float(1.5), c.y + Float(0.1), 0.0), SIMD3<Float>(c.x + Float(1.5), c.y - Float(0.1), 0.0)),
            (SIMD3<Float>(-3.0, 3.5, 0.0), SIMD3<Float>(3.0, -0.5, 0.0)),
        ]
        writeStep(step, body, grabOffset, events, rays)
    }
}

func runSoft3D() {
    var body = ParticleBody(
        kind: .soft,
        center: SIMD3<Float>(0.0, 2.3, 0.2),
        size: SIMD3<Float>(1.1, 0.9, 1.0),
        count: 20,
        is3D: true,
        pressure: 1.1,
        compressibility: 0.0015,
        minimumMeasure: 0.55,
        stiffness: 0.62,
        tearRatio: 0.0,
        damping: 2.2,
        pinned: false,
        velocity: SIMD3<Float>(0.3, -0.1, -0.25),
        seed: 1
    )

    var partner = ParticleBody(
        kind: .soft,
        center: SIMD3<Float>(-0.2, 0.65, 0.25),
        size: SIMD3<Float>(0.9, 0.8, 0.9),
        count: 20,
        is3D: true,
        pressure: 1.05,
        damping: 2.5
    )

    let colliders: [ParticleCollider] = [
        makeCollider(SIMD3<Float>(0.0, -0.4, 0.0), SIMD3<Float>(4.0, 0.4, 4.0), identityQuat, 0.0, 1, .max, false, true),
        makeCollider(SIMD3<Float>(0.2, 0.7, 0.1), SIMD3<Float>(0.9, 0.2, 0.8), makeQuat(0.55, 1.0, 2.0, 1.0), 0.06, 1, .max, false, true),
        makeCollider(SIMD3<Float>(-0.7, 1.1, -0.3), SIMD3<Float>(0.5, 0.4, 0.5), makeQuat(-0.4, 0.0, 1.0, 2.0), 0.1, 1, .max, false, true),
        makeCollider(SIMD3<Float>(0.0, 1.5, 0.0), SIMD3<Float>(1.5, 0.1, 1.5), identityQuat, 0.0, 1, .max, true, true),
        makeCollider(SIMD3<Float>(0.0, 1.5, -1.6), SIMD3<Float>(3.0, 2.5, 0.2), identityQuat, 0.0, 1, .max, false, true),
    ]
    let obstacles = ParticleObstacles(colliders, radius: body.radius)
    let partnerObstacles = ParticleObstacles(colliders, radius: partner.radius)

    let sensors: [ParticleSensor] = [
        ParticleSensor(key: 1, name: "s3_top", shape: makeCollider(SIMD3<Float>(0.0, 2.0, 0.0), SIMD3<Float>(2.0, 0.6, 2.0), identityQuat, 0.0, 1, .max, false, true)),
        ParticleSensor(key: 2, name: "s3_rot", shape: makeCollider(SIMD3<Float>(0.1, 1.1, 0.1), SIMD3<Float>(1.2, 0.5, 1.2), makeQuat(0.42, 0.3, -0.5, 0.8), 0.08, 1, .max, false, true)),
        ParticleSensor(key: 3, name: "s3_ow", shape: makeCollider(SIMD3<Float>(0.0, 1.5, 0.0), SIMD3<Float>(1.5, 0.1, 1.5), identityQuat, 0.0, 1, .max, true, true)),
    ]
    var tracker = ParticleSensorTracker()
    let gravity = SIMD3<Float>(0.0, -9.81, 0.0)

    writeInit("soft_3d", body)
    for step in 1...STEPS {
        var grabOffset: SIMD3<Float>? = nil
        if step == 12 {
            grabOffset = body.beginGrab(at: SIMD3<Float>(0.1, 2.2, 0.3), reach: 2.5)
        } else if step >= 13 && step <= 30 {
            let t = Float(step - 12)
            body.updateGrab(SIMD3<Float>(Float(0.1) + Float(0.03) * t, Float(2.0) - Float(0.04) * t, Float(0.3) - Float(0.02) * t))
        } else if step == 31 {
            body.updateGrab(nil)
        } else if step == 48 {
            body.kick(SIMD3<Float>(2.0, -12.0, -1.5), replacing: false)
        } else if step == 68 {
            body.move(by: SIMD3<Float>(-0.2, 0.5, 0.25))
        } else if step == 82 {
            let c = body.center
            body.rotate(by: makeQuat(0.42, 0.3, -0.5, 0.8), around: c)
        } else if step == 98 {
            body.kick(SIMD3<Float>(-0.6, 2.0, 0.8), replacing: true)
        }

        let surfaceList: [ParticleSurface] = ParticleSurface(partner).map { [$0] } ?? []
        let surfaces = ParticleSurfaces(surfaceList, radius: body.radius)
        body.step(
            gravity: gravity,
            acceleration: { pos, vel in
                SIMD3<Float>(Float(0.2) * pos.z - Float(0.1) * vel.x, Float(0.15) * pos.x, Float(-0.2) * pos.x + Float(0.05) * vel.z)
            },
            project: { pt, prev, _ in
                let p = obstacles.project(pt, previous: prev)
                return surfaces.project(p)
            }
        )
        partner.step(
            gravity: gravity,
            acceleration: { _, _ in .zero },
            project: { pt, prev, _ in partnerObstacles.project(pt, previous: prev) }
        )

        var events: [(String, Bool)] = []
        tracker.track(body, sensors: sensors) { name, entered in
            events.append((name, entered))
        }
        let c = body.center
        let rays: [(SIMD3<Float>, SIMD3<Float>)] = [
            (SIMD3<Float>(c.x - Float(1.5), c.y + Float(0.2), c.z - Float(1.2)), SIMD3<Float>(c.x + Float(1.5), c.y - Float(0.2), c.z + Float(1.2))),
            (SIMD3<Float>(0.0, 4.0, 2.0), SIMD3<Float>(0.2, -1.0, -1.5)),
        ]
        writeStep(step, body, grabOffset, events, rays)
    }
}

func runRopeTear() {
    var body = ParticleBody(
        kind: .rope,
        center: SIMD3<Float>(0.0, 2.5, 0.0),
        size: SIMD3<Float>(2.2, 0.2, 0.2),
        count: 12,
        stiffness: 0.75,
        tearRatio: 1.35,
        damping: 1.5,
        pinned: true,
        velocity: SIMD3<Float>(0.0, -1.0, 0.0)
    )

    let softBase = ParticleBody(
        kind: .soft,
        center: SIMD3<Float>(0.3, 0.9, 0.0),
        size: SIMD3<Float>(0.9, 0.9, 0.2),
        count: 12
    )
    let surfaceList: [ParticleSurface] = ParticleSurface(softBase).map { [$0] } ?? []
    let surfaces = ParticleSurfaces(surfaceList, radius: body.radius)

    let colliders: [ParticleCollider] = [
        makeCollider(SIMD3<Float>(0.0, -0.5, 0.0), SIMD3<Float>(4.0, 0.5, 1.0), identityQuat, 0.0, 1, .max, false, false),
        makeCollider(SIMD3<Float>(-0.3, 1.6, 0.0), SIMD3<Float>(0.25, 0.25, 0.5), makeQuat(0.35, 0.0, 0.0, 1.0), 0.12, 1, .max, false, false),
        makeCollider(SIMD3<Float>(0.4, 1.4, 0.0), SIMD3<Float>(1.0, 0.1, 0.5), identityQuat, 0.0, 1, .max, true, false),
    ]
    let obstacles = ParticleObstacles(colliders, radius: body.radius)

    let sensors: [ParticleSensor] = [
        ParticleSensor(key: 5, name: "rope_hi", shape: makeCollider(SIMD3<Float>(0.0, 2.2, 0.0), SIMD3<Float>(2.5, 0.5, 1.0), identityQuat, 0.0, 1, .max, false, false)),
        ParticleSensor(key: 6, name: "rope_lo", shape: makeCollider(SIMD3<Float>(0.5, 0.8, 0.0), SIMD3<Float>(2.5, 0.8, 1.0), makeQuat(-0.2, 0.0, 0.0, 1.0), 0.05, 1, .max, false, false)),
    ]
    var tracker = ParticleSensorTracker()
    let gravity = SIMD3<Float>(0.0, -9.81, 0.0)

    writeInit("rope_tear", body)
    for step in 1...STEPS {
        var grabOffset: SIMD3<Float>? = nil
        if step == 10 {
            grabOffset = body.beginGrab(at: SIMD3<Float>(1.1, 2.4, 0.0), reach: 3.0)
        } else if step >= 11 && step <= 45 {
            let t = Float(step - 10)
            body.updateGrab(SIMD3<Float>(Float(1.1) + Float(0.12) * t, Float(2.2) - Float(0.1) * t, 0.0))
        } else if step == 46 {
            body.updateGrab(nil)
        } else if step == 65 {
            body.kick(SIMD3<Float>(-1.8, 1.5, 0.0), replacing: false)
        } else if step == 80 {
            body.move(by: SIMD3<Float>(0.2, 0.3, 0.0))
        } else if step == 95 {
            let c = body.center
            body.rotate(by: makeQuat(0.3, 0.0, 0.0, 1.0), around: c)
        }

        body.step(
            gravity: gravity,
            acceleration: { pos, vel in
                SIMD3<Float>(Float(0.4) * pos.y - Float(0.05) * vel.x, Float(-0.1) * vel.y, 0.0)
            },
            project: { pt, prev, _ in
                let p = obstacles.project(pt, previous: prev)
                return surfaces.project(p)
            }
        )

        var events: [(String, Bool)] = []
        tracker.track(body, sensors: sensors) { name, entered in
            events.append((name, entered))
        }
        let pMid = body.positions[body.positions.count / 2]
        let rays: [(SIMD3<Float>, SIMD3<Float>)] = [
            (SIMD3<Float>(pMid.x, pMid.y + Float(1.0), 0.0), SIMD3<Float>(pMid.x, pMid.y - Float(1.0), 0.0)),
            (SIMD3<Float>(-1.5, 2.6, 0.0), SIMD3<Float>(2.0, 0.5, 0.0)),
        ]
        writeStep(step, body, grabOffset, events, rays)
    }
}

func runChain3D() {
    var body = ParticleBody(
        kind: .chain,
        center: SIMD3<Float>(0.0, 2.6, 0.0),
        size: SIMD3<Float>(2.4, 0.22, 0.22),
        count: 14,
        is3D: true,
        stiffness: 0.8,
        tearRatio: 1.6,
        damping: 1.8,
        pinned: true,
        velocity: SIMD3<Float>(0.2, -0.5, 0.4)
    )

    let softBase = ParticleBody(
        kind: .soft,
        center: SIMD3<Float>(0.2, 1.1, 0.15),
        size: SIMD3<Float>(0.9, 0.9, 0.9),
        count: 20,
        is3D: true
    )
    let surfaceList: [ParticleSurface] = ParticleSurface(softBase).map { [$0] } ?? []
    let surfaces = ParticleSurfaces(surfaceList, radius: body.radius)

    let colliders: [ParticleCollider] = [
        makeCollider(SIMD3<Float>(0.0, -0.4, 0.0), SIMD3<Float>(4.0, 0.4, 4.0), identityQuat, 0.0, 1, .max, false, true),
        makeCollider(SIMD3<Float>(0.0, 1.5, -0.1), SIMD3<Float>(0.7, 0.2, 0.6), makeQuat(0.55, 1.0, 2.0, 1.0), 0.07, 1, .max, false, true),
        makeCollider(SIMD3<Float>(0.5, 1.8, 0.2), SIMD3<Float>(1.0, 0.1, 1.0), identityQuat, 0.0, 1, .max, true, true),
    ]
    let obstacles = ParticleObstacles(colliders, radius: body.radius)

    let sensors: [ParticleSensor] = [
        ParticleSensor(key: 11, name: "ch_a", shape: makeCollider(SIMD3<Float>(0.0, 2.0, 0.0), SIMD3<Float>(2.0, 0.8, 1.5), identityQuat, 0.0, 1, .max, false, true)),
        ParticleSensor(key: 12, name: "ch_b", shape: makeCollider(SIMD3<Float>(0.4, 1.2, 0.3), SIMD3<Float>(1.4, 0.7, 1.2), makeQuat(0.42, 0.3, -0.5, 0.8), 0.05, 1, .max, false, true)),
    ]
    var tracker = ParticleSensorTracker()
    let gravity = SIMD3<Float>(0.0, -9.81, 0.0)

    writeInit("chain_3d", body)
    for step in 1...STEPS {
        var grabOffset: SIMD3<Float>? = nil
        if step == 18 {
            grabOffset = body.beginGrab(at: SIMD3<Float>(1.2, 2.5, 0.1), reach: 3.0)
        } else if step >= 19 && step <= 40 {
            let t = Float(step - 18)
            body.updateGrab(SIMD3<Float>(Float(1.2) + Float(0.08) * t, Float(2.3) - Float(0.06) * t, Float(0.1) + Float(0.07) * t))
        } else if step == 41 {
            body.updateGrab(nil)
        } else if step == 60 {
            body.kick(SIMD3<Float>(-1.0, 1.2, -1.8), replacing: false)
        } else if step == 78 {
            body.move(by: SIMD3<Float>(0.0, 0.25, -0.2))
        } else if step == 92 {
            let c = body.center
            body.rotate(by: makeQuat(0.42, 0.3, -0.5, 0.8), around: c)
        }

        body.step(
            gravity: gravity,
            acceleration: { pos, vel in
                SIMD3<Float>(Float(-0.15) * pos.z, Float(0.1) * pos.x - Float(0.05) * vel.y, Float(0.25) * pos.x)
            },
            project: { pt, prev, _ in
                let p = obstacles.project(pt, previous: prev)
                return surfaces.project(p)
            }
        )

        var events: [(String, Bool)] = []
        tracker.track(body, sensors: sensors) { name, entered in
            events.append((name, entered))
        }
        let pMid = body.positions[6]
        let rays: [(SIMD3<Float>, SIMD3<Float>)] = [
            (SIMD3<Float>(pMid.x, pMid.y + Float(1.0), pMid.z - Float(1.0)), SIMD3<Float>(pMid.x, pMid.y - Float(1.0), pMid.z + Float(1.0))),
            (SIMD3<Float>(-1.2, 2.5, 1.5), SIMD3<Float>(1.5, 0.5, -1.5)),
        ]
        writeStep(step, body, grabOffset, events, rays)
    }
}

func runCloth2D() {
    var body = ParticleBody(
        kind: .cloth,
        center: SIMD3<Float>(0.0, 2.4, 0.0),
        size: SIMD3<Float>(1.8, 1.6, 0.2),
        count: 25,
        stiffness: 0.7,
        tearRatio: 1.4,
        damping: 2.0,
        pinned: true,
        velocity: SIMD3<Float>(0.5, 0.0, 0.0)
    )

    let softBase = ParticleBody(
        kind: .soft,
        center: SIMD3<Float>(0.1, 1.2, 0.0),
        size: SIMD3<Float>(0.8, 0.8, 0.2),
        count: 12
    )
    let surfaceList: [ParticleSurface] = ParticleSurface(softBase).map { [$0] } ?? []
    let surfaces = ParticleSurfaces(surfaceList, radius: body.radius)

    let colliders: [ParticleCollider] = [
        makeCollider(SIMD3<Float>(0.0, -0.5, 0.0), SIMD3<Float>(4.0, 0.5, 1.0), identityQuat, 0.0, 1, .max, false, false),
        makeCollider(SIMD3<Float>(-0.5, 1.5, 0.0), SIMD3<Float>(0.3, 0.2, 0.5), makeQuat(0.35, 0.0, 0.0, 1.0), 0.1, 1, .max, false, false),
        makeCollider(SIMD3<Float>(0.5, 1.7, 0.0), SIMD3<Float>(0.8, 0.1, 0.5), identityQuat, 0.0, 1, .max, true, false),
    ]
    let obstacles = ParticleObstacles(colliders, radius: body.radius)

    let sensors: [ParticleSensor] = [
        ParticleSensor(key: 21, name: "c2_top", shape: makeCollider(SIMD3<Float>(0.0, 2.2, 0.0), SIMD3<Float>(2.0, 0.7, 1.0), identityQuat, 0.0, 1, .max, false, false)),
        ParticleSensor(key: 22, name: "c2_bot", shape: makeCollider(SIMD3<Float>(0.3, 0.9, 0.0), SIMD3<Float>(1.8, 0.7, 1.0), makeQuat(0.2, 0.0, 0.0, 1.0), 0.05, 1, .max, false, false)),
    ]
    var tracker = ParticleSensorTracker()
    let gravity = SIMD3<Float>(0.0, -9.81, 0.0)

    writeInit("cloth_2d", body)
    for step in 1...STEPS {
        var grabOffset: SIMD3<Float>? = nil
        if step == 14 {
            grabOffset = body.beginGrab(at: SIMD3<Float>(0.0, 3.0, 0.0), reach: 3.0)
        } else if step >= 15 && step <= 48 {
            let t = Float(step - 14)
            body.updateGrab(SIMD3<Float>(Float(0.11) * t, Float(2.8) - Float(0.12) * t, 0.0))
        } else if step == 49 {
            body.updateGrab(nil)
        } else if step == 66 {
            body.kick(SIMD3<Float>(-1.2, 1.8, 0.0), replacing: false)
        } else if step == 82 {
            body.move(by: SIMD3<Float>(-0.15, 0.2, 0.0))
        } else if step == 96 {
            let c = body.center
            body.rotate(by: makeQuat(-0.3, 0.0, 0.0, 1.0), around: c)
        }

        body.step(
            gravity: gravity,
            acceleration: { pos, vel in
                SIMD3<Float>(Float(0.3) * pos.y - Float(0.05) * vel.x, Float(0.1) * pos.x, 0.0)
            },
            project: { pt, prev, _ in
                let p = obstacles.project(pt, previous: prev)
                return surfaces.project(p)
            }
        )

        var events: [(String, Bool)] = []
        tracker.track(body, sensors: sensors) { name, entered in
            events.append((name, entered))
        }
        let c = body.center
        let rays: [(SIMD3<Float>, SIMD3<Float>)] = [
            (SIMD3<Float>(c.x - Float(1.5), c.y, 0.0), SIMD3<Float>(c.x + Float(1.5), c.y, 0.0)),
            (SIMD3<Float>(c.x, c.y + Float(1.5), 0.0), SIMD3<Float>(c.x, c.y - Float(1.5), 0.0)),
        ]
        writeStep(step, body, grabOffset, events, rays)
    }
}

func runCloth3D() {
    var body = ParticleBody(
        kind: .cloth,
        center: SIMD3<Float>(0.0, 2.5, 0.0),
        size: SIMD3<Float>(1.8, 1.6, 0.2),
        count: 25,
        is3D: true,
        stiffness: 0.72,
        tearRatio: 1.38,
        damping: 1.8,
        pinned: true,
        velocity: SIMD3<Float>(0.2, -0.2, 0.9)
    )

    let softBase = ParticleBody(
        kind: .soft,
        center: SIMD3<Float>(0.0, 1.6, 0.4),
        size: SIMD3<Float>(0.85, 0.85, 0.85),
        count: 20,
        is3D: true
    )
    let surfaceList: [ParticleSurface] = ParticleSurface(softBase).map { [$0] } ?? []
    let surfaces = ParticleSurfaces(surfaceList, radius: body.radius)

    let colliders: [ParticleCollider] = [
        makeCollider(SIMD3<Float>(0.0, -0.4, 0.0), SIMD3<Float>(4.0, 0.4, 4.0), identityQuat, 0.0, 1, .max, false, true),
        makeCollider(SIMD3<Float>(-0.3, 1.4, -0.3), SIMD3<Float>(0.6, 0.25, 0.5), makeQuat(0.55, 1.0, 2.0, 1.0), 0.08, 1, .max, false, true),
        makeCollider(SIMD3<Float>(0.2, 1.8, 0.0), SIMD3<Float>(1.2, 0.1, 1.2), identityQuat, 0.0, 1, .max, true, true),
    ]
    let obstacles = ParticleObstacles(colliders, radius: body.radius)

    let sensors: [ParticleSensor] = [
        ParticleSensor(key: 31, name: "c3_front", shape: makeCollider(SIMD3<Float>(0.0, 2.0, 0.5), SIMD3<Float>(2.0, 1.2, 0.6), identityQuat, 0.0, 1, .max, false, true)),
        ParticleSensor(key: 32, name: "c3_back", shape: makeCollider(SIMD3<Float>(0.0, 1.8, -0.5), SIMD3<Float>(2.0, 1.2, 0.6), makeQuat(-0.4, 0.0, 1.0, 2.0), 0.04, 1, .max, false, true)),
    ]
    var tracker = ParticleSensorTracker()
    let gravity = SIMD3<Float>(0.0, -9.81, 0.0)

    writeInit("cloth_3d", body)
    for step in 1...STEPS {
        var grabOffset: SIMD3<Float>? = nil
        if step == 16 {
            grabOffset = body.beginGrab(at: SIMD3<Float>(0.0, 1.7, 0.1), reach: 3.0)
        } else if step >= 17 && step <= 50 {
            let t = Float(step - 16)
            body.updateGrab(SIMD3<Float>(Float(0.07) * t, Float(1.7) - Float(0.1) * t, Float(0.1) + Float(0.1) * t))
        } else if step == 51 {
            body.updateGrab(nil)
        } else if step == 68 {
            body.kick(SIMD3<Float>(-0.8, 1.5, -2.0), replacing: false)
        } else if step == 84 {
            body.move(by: SIMD3<Float>(0.1, 0.2, -0.15))
        } else if step == 98 {
            let c = body.center
            body.rotate(by: makeQuat(0.42, 0.3, -0.5, 0.8), around: c)
        }

        body.step(
            gravity: gravity,
            acceleration: { pos, vel in
                SIMD3<Float>(Float(-0.2) * pos.z, Float(0.1) * pos.x, Float(1.2) - Float(0.1) * vel.z)
            },
            project: { pt, prev, _ in
                let p = obstacles.project(pt, previous: prev)
                return surfaces.project(p)
            }
        )

        var events: [(String, Bool)] = []
        tracker.track(body, sensors: sensors) { name, entered in
            events.append((name, entered))
        }
        let c = body.center
        let rays: [(SIMD3<Float>, SIMD3<Float>)] = [
            (SIMD3<Float>(c.x, c.y, c.z - Float(2.0)), SIMD3<Float>(c.x, c.y, c.z + Float(2.0))),
            (SIMD3<Float>(c.x - Float(1.0), c.y + Float(0.5), c.z - Float(1.5)), SIMD3<Float>(c.x + Float(1.0), c.y - Float(0.5), c.z + Float(1.5))),
        ]
        writeStep(step, body, grabOffset, events, rays)
    }
}

func runFluid() {
    var body = ParticleBody(
        kind: .fluid,
        center: SIMD3<Float>(0.0, 1.6, 0.0),
        size: SIMD3<Float>(1.4, 1.2, 0.2),
        count: 24,
        damping: 1.2,
        velocity: SIMD3<Float>(0.3, -0.4, 0.0),
        seed: 42
    )

    let softBase = ParticleBody(
        kind: .soft,
        center: SIMD3<Float>(-0.4, 0.45, 0.0),
        size: SIMD3<Float>(0.7, 0.7, 0.2),
        count: 12
    )
    let surfaceList: [ParticleSurface] = ParticleSurface(softBase).map { [$0] } ?? []
    let surfaces = ParticleSurfaces(surfaceList, radius: body.radius)

    let colliders: [ParticleCollider] = [
        makeCollider(SIMD3<Float>(0.0, -0.4, 0.0), SIMD3<Float>(3.0, 0.4, 1.0), identityQuat, 0.04, 1, .max, false, false),
        makeCollider(SIMD3<Float>(-1.4, 1.2, 0.0), SIMD3<Float>(0.2, 2.0, 1.0), identityQuat, 0.05, 1, .max, false, false),
        makeCollider(SIMD3<Float>(1.4, 1.2, 0.0), SIMD3<Float>(0.2, 2.0, 1.0), identityQuat, 0.05, 1, .max, false, false),
        makeCollider(SIMD3<Float>(0.4, 0.8, 0.0), SIMD3<Float>(0.6, 0.12, 0.6), makeQuat(-0.35, 0.0, 0.0, 1.0), 0.06, 1, .max, false, false),
        makeCollider(SIMD3<Float>(-0.2, 1.2, 0.0), SIMD3<Float>(0.8, 0.08, 0.6), identityQuat, 0.0, 1, .max, true, false),
    ]
    let obstacles = ParticleObstacles(colliders, radius: body.radius)

    let sensors: [ParticleSensor] = [
        ParticleSensor(key: 100, name: "fl_top", shape: makeCollider(SIMD3<Float>(0.0, 1.6, 0.0), SIMD3<Float>(1.2, 0.5, 1.0), identityQuat, 0.0, 1, .max, false, false)),
        ParticleSensor(key: 50, name: "fl_left", shape: makeCollider(SIMD3<Float>(-0.6, 0.7, 0.0), SIMD3<Float>(0.6, 0.7, 1.0), identityQuat, 0.0, 1, .max, false, false)),
        ParticleSensor(key: 75, name: "fl_right", shape: makeCollider(SIMD3<Float>(0.6, 0.7, 0.0), SIMD3<Float>(0.6, 0.7, 1.0), makeQuat(0.2, 0.0, 0.0, 1.0), 0.04, 1, .max, false, false)),
    ]
    var tracker = ParticleSensorTracker()
    let gravity = SIMD3<Float>(0.0, -9.81, 0.0)

    writeInit("fluid", body)
    for step in 1...STEPS {
        var grabOffset: SIMD3<Float>? = nil
        if step == 20 {
            grabOffset = body.beginGrab(at: SIMD3<Float>(0.0, 1.0, 0.0), reach: 2.0)
        } else if step >= 21 && step <= 36 {
            let t = Float(step - 20)
            body.updateGrab(SIMD3<Float>(Float(-0.04) * t, Float(1.0) + Float(0.05) * t, 0.0))
        } else if step == 37 {
            body.updateGrab(nil)
        } else if step == 55 {
            body.kick(SIMD3<Float>(1.4, 3.0, 0.0), replacing: false)
        } else if step == 72 {
            body.move(by: SIMD3<Float>(0.0, 1.6, 0.0))
        } else if step == 88 {
            let c = body.center
            body.rotate(by: makeQuat(0.5, 0.0, 0.0, 1.0), around: c)
        } else if step == 104 {
            body.kick(SIMD3<Float>(-1.0, -2.0, 0.0), replacing: true)
        }

        body.step(
            gravity: gravity,
            acceleration: { pos, vel in
                SIMD3<Float>(Float(-0.25) * pos.x - Float(0.04) * vel.x, Float(0.1) * pos.x, 0.0)
            },
            project: { pt, prev, _ in
                let p = obstacles.project(pt, previous: prev)
                return surfaces.project(p)
            }
        )

        var events: [(String, Bool)] = []
        tracker.track(body, sensors: sensors) { name, entered in
            events.append((name, entered))
        }
        let c = body.center
        let rays: [(SIMD3<Float>, SIMD3<Float>)] = [
            (SIMD3<Float>(c.x - Float(1.5), c.y, 0.0), SIMD3<Float>(c.x + Float(1.5), c.y, 0.0)),
            (SIMD3<Float>(0.0, 2.5, 0.0), SIMD3<Float>(0.2, -0.5, 0.0)),
        ]
        writeStep(step, body, grabOffset, events, rays)
    }
}

func runParticles() {
    var body = ParticleBody(
        kind: .particles,
        center: SIMD3<Float>(0.0, 1.8, 0.0),
        size: SIMD3<Float>(1.3, 1.1, 0.2),
        count: 22,
        damping: 1.5,
        velocity: SIMD3<Float>(-0.4, 0.2, 0.0),
        seed: 1337
    )

    let softBase = ParticleBody(
        kind: .soft,
        center: SIMD3<Float>(0.45, 0.5, 0.0),
        size: SIMD3<Float>(0.75, 0.75, 0.2),
        count: 12
    )
    let surfaceList: [ParticleSurface] = ParticleSurface(softBase).map { [$0] } ?? []
    let surfaces = ParticleSurfaces(surfaceList, radius: body.radius)

    let colliders: [ParticleCollider] = [
        makeCollider(SIMD3<Float>(0.0, -0.4, 0.0), SIMD3<Float>(3.0, 0.4, 1.0), identityQuat, 0.03, 1, .max, false, false),
        makeCollider(SIMD3<Float>(-1.5, 1.2, 0.0), SIMD3<Float>(0.2, 2.0, 1.0), identityQuat, 0.06, 1, .max, false, false),
        makeCollider(SIMD3<Float>(1.5, 1.2, 0.0), SIMD3<Float>(0.2, 2.0, 1.0), identityQuat, 0.06, 1, .max, false, false),
        makeCollider(SIMD3<Float>(-0.3, 0.9, 0.0), SIMD3<Float>(0.55, 0.14, 0.5), makeQuat(0.45, 0.0, 0.0, 1.0), 0.08, 1, .max, false, false),
        makeCollider(SIMD3<Float>(0.1, 1.35, 0.0), SIMD3<Float>(0.9, 0.08, 0.5), identityQuat, 0.0, 1, .max, true, false),
    ]
    let obstacles = ParticleObstacles(colliders, radius: body.radius)

    let sensors: [ParticleSensor] = [
        ParticleSensor(key: 200, name: "pt_a", shape: makeCollider(SIMD3<Float>(0.0, 1.7, 0.0), SIMD3<Float>(1.3, 0.5, 1.0), identityQuat, 0.0, 1, .max, false, false)),
        ParticleSensor(key: 150, name: "pt_b", shape: makeCollider(SIMD3<Float>(0.0, 0.5, 0.0), SIMD3<Float>(1.3, 0.5, 1.0), makeQuat(-0.25, 0.0, 0.0, 1.0), 0.05, 1, .max, false, false)),
        ParticleSensor(key: 175, name: "pt_ow", shape: makeCollider(SIMD3<Float>(0.1, 1.35, 0.0), SIMD3<Float>(0.9, 0.08, 0.5), identityQuat, 0.0, 1, .max, true, false)),
    ]
    var tracker = ParticleSensorTracker()
    let gravity = SIMD3<Float>(0.0, -9.81, 0.0)

    writeInit("particles", body)
    for step in 1...STEPS {
        var grabOffset: SIMD3<Float>? = nil
        if step == 12 {
            grabOffset = body.beginGrab(at: SIMD3<Float>(0.0, 1.6, 0.0), reach: 2.0)
        } else if step >= 13 && step <= 28 {
            let t = Float(step - 12)
            body.updateGrab(SIMD3<Float>(Float(0.05) * t, Float(1.5) - Float(0.03) * t, 0.0))
        } else if step == 29 {
            body.updateGrab(nil)
        } else if step == 44 {
            body.kick(SIMD3<Float>(3.5, -15.0, 0.0), replacing: false)
        } else if step == 66 {
            body.move(by: SIMD3<Float>(-0.2, 1.2, 0.0))
        } else if step == 84 {
            let c = body.center
            body.rotate(by: makeQuat(-0.6, 0.0, 0.0, 1.0), around: c)
        } else if step == 102 {
            body.kick(SIMD3<Float>(0.8, 2.2, 0.0), replacing: true)
        }

        body.step(
            gravity: gravity,
            acceleration: { pos, vel in
                SIMD3<Float>(Float(0.2) * pos.y - Float(0.05) * vel.x, Float(-0.15) * pos.x, 0.0)
            },
            project: { pt, prev, _ in
                let p = obstacles.project(pt, previous: prev)
                return surfaces.project(p)
            }
        )

        var events: [(String, Bool)] = []
        tracker.track(body, sensors: sensors) { name, entered in
            events.append((name, entered))
        }
        let c = body.center
        let rays: [(SIMD3<Float>, SIMD3<Float>)] = [
            (SIMD3<Float>(c.x - Float(1.5), c.y + Float(0.05), 0.0), SIMD3<Float>(c.x + Float(1.5), c.y - Float(0.05), 0.0)),
            (SIMD3<Float>(-1.0, 2.5, 0.0), SIMD3<Float>(1.0, -0.5, 0.0)),
        ]
        writeStep(step, body, grabOffset, events, rays)
    }
}

func runSleepTest() {
    var body = ParticleBody(
        kind: .soft,
        center: SIMD3<Float>(0.0, 0.5, 0.0),
        size: SIMD3<Float>(0.8, 0.8, 0.2),
        count: 10,
        damping: 25.0,
        velocity: SIMD3<Float>(0.002, -0.001, 0.0)
    )

    writeInit("sleep_test", body)
    for step in 1...STEPS {
        body.step(gravity: .zero)
        let rays: [(SIMD3<Float>, SIMD3<Float>)] = [
            (SIMD3<Float>(-1.0, 0.5, 0.0), SIMD3<Float>(1.0, 0.5, 0.0)),
        ]
        writeStep(step, body, nil, [], rays)
    }
}

runPrelude()
runSoft2D()
runSoft3D()
runRopeTear()
runChain3D()
runCloth2D()
runCloth3D()
runFluid()
runParticles()
runSleepTest()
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

    deform_srcs = sorted((sources / "LoomDeformables").glob("*.swift"))
    deform_obj = build_dir / "LoomDeformables.o"
    deform_mod = build_dir / "LoomDeformables.swiftmodule"
    subprocess.run(
        [
            *common,
            "-I",
            str(build_dir),
            "-parse-as-library",
            "-emit-object",
            "-emit-module",
            "-module-name",
            "LoomDeformables",
            "-emit-module-path",
            str(deform_mod),
            *[str(p) for p in deform_srcs],
            "-o",
            str(deform_obj),
        ],
        check=True,
        cwd=build_dir,
        env=env,
    )

    driver = build_dir / "main.swift"
    driver.write_text(SWIFT_DRIVER)
    exe = build_dir / "swift-deformables"
    subprocess.run(
        [
            *common,
            "-I",
            str(build_dir),
            str(driver),
            str(deform_obj),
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
    exe = rust_dir / "compare_deformables"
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
            "compare_deformables",
            *opt_flags,
            "--extern",
            f"loom_physics={rlib}",
            str(crate / "examples" / "compare_deformables.rs"),
            "-o",
            str(exe),
        ],
        check=True,
        env=env,
    )
    return exe


def compare_outputs(label: str, swift_lines: list[str], rust_lines: list[str]) -> tuple[bool, dict]:
    if len(swift_lines) != len(rust_lines):
        print(f"[{label}] line count mismatch: Swift={len(swift_lines)} Rust={len(rust_lines)}")
        return False, {}

    current_scene = "<prelude>"
    current_step = 0
    scene_stats: dict[str, dict] = {}
    total_floats = 0
    matched_floats = 0
    total_steps = 0
    exact_steps = 0
    step_had_diff = False
    prelude_diffs = []

    def ensure_scene(name: str) -> dict:
        if name not in scene_stats:
            scene_stats[name] = {
                "steps": 0,
                "exact_steps": 0,
                "floats": 0,
                "matched_floats": 0,
                "max_ulp": 0,
                "torn_total": 0,
                "slept": False,
                "events": 0,
                "ray_hits": 0,
                "first_diff": None,
            }
        return scene_stats[name]

    def record_float(st: dict | None, h_s: str, h_r: str, desc: str) -> bool:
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
                st["first_diff"] = (
                    current_step,
                    desc,
                    h_s,
                    hex_to_f32(h_s),
                    h_r,
                    hex_to_f32(h_r),
                    u,
                )
        else:
            prelude_diffs.append((desc, h_s, hex_to_f32(h_s), h_r, hex_to_f32(h_r), u))
        return False

    def finish_step():
        nonlocal exact_steps, step_had_diff
        if current_step > 0 and current_scene in scene_stats:
            if not step_had_diff:
                exact_steps += 1
                scene_stats[current_scene]["exact_steps"] += 1
        step_had_diff = False

    for idx, (sl, rl) in enumerate(zip(swift_lines, rust_lines)):
        if sl.startswith("QUAT "):
            sp = sl.split()
            rp = rl.split()
            for comp, cname in enumerate(("x", "y", "z", "w")):
                record_float(None, sp[2 + comp], rp[2 + comp], f"QUAT {sp[1]}.{cname}")
            continue

        if sl.startswith("SCENE "):
            finish_step()
            current_scene = sl.split()[1]
            current_step = 0
            ensure_scene(current_scene)
            if sl != rl:
                scene_stats[current_scene]["first_diff"] = (0, "SCENE", sl, 0.0, rl, 0.0, -1)
            continue

        st = ensure_scene(current_scene)

        if sl.startswith("INIT "):
            sp = dict(tok.split("=", 1) for tok in sl.split()[1:])
            rp = dict(tok.split("=", 1) for tok in rl.split()[1:])
            record_float(st, sp["radius"], rp["radius"], "INIT.radius")
            record_float(st, sp["rest_measure"], rp["rest_measure"], "INIT.rest_measure")
            for k in ("n", "edges", "tris"):
                if sp[k] != rp[k] and st["first_diff"] is None:
                    st["first_diff"] = (0, f"INIT.{k}", sp[k], 0.0, rp[k], 0.0, -1)
            continue

        if sl.startswith("STEP "):
            finish_step()
            sp_tokens = sl.split()
            rp_tokens = rl.split()
            current_step = int(sp_tokens[1])
            total_steps += 1
            st["steps"] += 1
            sp = dict(tok.split("=", 1) for tok in sp_tokens[2:])
            rp = dict(tok.split("=", 1) for tok in rp_tokens[2:])
            st["torn_total"] += int(sp["torn"])
            if sp["sleeping"] == "1":
                st["slept"] = True
            if sp["events"] != "-":
                st["events"] += len(sp["events"].split(";"))
            for k in ("sleeping", "torn", "intact", "atris", "events"):
                if sp[k] != rp[k]:
                    step_had_diff = True
                    if st["first_diff"] is None:
                        st["first_diff"] = (current_step, f"STEP.{k}", sp[k], 0.0, rp[k], 0.0, -1)
            if sp["grab"] != rp["grab"]:
                step_had_diff = True
                if sp["grab"] != "none" and rp["grab"] != "none":
                    for ci, (a, b) in enumerate(zip(sp["grab"].split(","), rp["grab"].split(","))):
                        record_float(st, a, b, f"grab[{ci}]")
                else:
                    if st["first_diff"] is None:
                        st["first_diff"] = (current_step, "grab", sp["grab"], 0.0, rp["grab"], 0.0, -1)
            elif sp["grab"] != "none":
                for ci, a in enumerate(sp["grab"].split(",")):
                    record_float(st, a, a, f"grab[{ci}]")

            for rkey in sorted(k for k in sp if k.startswith("ray")):
                if sp[rkey] != "none":
                    st["ray_hits"] += 1
                if sp[rkey] == "none" and rp[rkey] == "none":
                    continue
                if sp[rkey] == "none" or rp[rkey] == "none":
                    step_had_diff = True
                    if st["first_diff"] is None:
                        st["first_diff"] = (current_step, rkey, sp[rkey], 0.0, rp[rkey], 0.0, -1)
                    continue
                svals = sp[rkey].split(",")
                rvals = rp[rkey].split(",")
                for ci, cname in enumerate(("frac", "nx", "ny", "nz")):
                    if not record_float(st, svals[ci], rvals[ci], f"{rkey}.{cname}"):
                        step_had_diff = True
            continue

        if sl.startswith("P "):
            sp = sl.split()
            rp = rl.split()
            pidx = sp[1]
            names = ("pos.x", "pos.y", "pos.z", "prev.x", "prev.y", "prev.z")
            for ci, cname in enumerate(names):
                if not record_float(st, sp[2 + ci], rp[2 + ci], f"P[{pidx}].{cname}"):
                    step_had_diff = True
            continue

        if sl != rl:
            step_had_diff = True
            if st["first_diff"] is None:
                st["first_diff"] = (current_step, f"line {idx}", sl, 0.0, rl, 0.0, -1)

    finish_step()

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
            f"  {name:12s} | steps {st['exact_steps']:3d}/{st['steps']:3d} | "
            f"floats {st['matched_floats']:6d}/{st['floats']:6d} | "
            f"torn={st['torn_total']:2d} slept={int(st['slept'])} events={st['events']:2d} ray_hits={st['ray_hits']:3d} | {status}"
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
        description="Step-by-step bit-exact Swift-vs-Rust differential comparator for LoomDeformables."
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
