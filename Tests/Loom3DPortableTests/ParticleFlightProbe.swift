import Foundation
@testable import Loom3D
import LoomSIMD

struct ParticleFlightProbe {
    private static let bisections = 10
    private static let indexHashFactor: UInt32 = 0x8DA6_B343
    private static let seedHashFactor: UInt32 = 0xD816_3841
    private static let inverseSeedHashFactor: UInt32 = 0xC5C1_D7C1

    let system: ParticlesGPU
    let heights: ParticleHeights3D?
    let clock: Float
    let wraps: Float
    private let time: Double
    private let step = ParticleFlight3D()
    let eye: F3
    let right: F3
    let up: F3

    init(_ system: ParticlesGPU, heights: ParticleHeights3D?, time: Double, eye: F3, right: F3, up: F3) {
        self.system = system
        self.time = time
        self.heights = system.grid.w > 0.5 ? heights : nil
        clock = Float(time.truncatingRemainder(dividingBy: ScenePhases3D.clockWrap))
        wraps = Float((time / ScenePhases3D.clockWrap).rounded(.down))
        (self.eye, self.right, self.up) = (eye, right, up)
    }

    var count: Int { Int(system.counts.y) }
    var splashes: Int { Int(system.counts.z & 255) }

    struct Particle {
        var hash: UInt32
        var life: Float
        var age: Float
        var start: F3
        var velocity: F3
        var phase: Float
        var landing: Float?
    }

    private static func fract(_ x: Float) -> Float { min(x - x.rounded(.down), 0x1.fffffep-1) }

    private static func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }

    private static func first(_ v: F4) -> F3 { F3(v.x, v.y, v.z) }

    static func hash(_ x: Int, _ y: UInt32) -> UInt32 {
        var h = UInt32(truncatingIfNeeded: x) &* indexHashFactor &+ y &* seedHashFactor
        h ^= h >> 15
        h = h &* 0x2C1B_3C6D
        h ^= h >> 12
        h = h &* 0x297A_2D39
        h ^= h >> 15
        return h
    }

    static func random(_ hash: UInt32, _ salt: UInt32) -> Float {
        var x = hash ^ (salt &* 0x9E37_79B9)
        x ^= x >> 16
        x = x &* 0x7FEB_352D
        x ^= x >> 15
        x = x &* 0x846C_A68B
        x ^= x >> 16
        return Float(x & 0xFF_FFFF) / 16_777_216
    }

    private func ground(_ p: F3) -> Float { heights?.height(p.x, p.z) ?? 0 }

    private func wrapped(_ p: F3) -> F3 {
        let span = system.boxSize.w
        guard span > 0 else { return p }
        return F3(system.box.x + (Self.fract((p.x - system.box.x) / span + 0.5) - 0.5) * span, p.y,
                  system.box.z + (Self.fract((p.z - system.box.z) / span + 0.5) - 0.5) * span)
    }

    func position(_ p: Particle, at age: Float) -> F3 {
        let drag = system.velocityLow.w, a = Self.first(system.accel), wander = system.accel.w
        var place = p.start
        if drag > 1e-3 {
            let settled = a / drag, reach: Float = (1 - exp(-drag * age)) / drag
            place += settled * age
            place += (p.velocity - settled) * reach
        } else {
            place += p.velocity * age
            place += a * (0.5 * age * age)
        }
        if wander > 0 {
            let x: Float = sin(age * 1.7 + p.phase), y: Float = sin(age * 1.3 + p.phase * 1.9) * 0.6, z: Float = sin(age * 1.1 + p.phase * 2.7)
            place += F3(x, y, z) * wander
        }
        return wrapped(place)
    }

    func velocity(_ p: Particle, at age: Float) -> F3 {
        let drag = system.velocityLow.w, a = Self.first(system.accel)
        guard drag > 1e-3 else { return p.velocity + a * age }
        let settled = a / drag
        return settled + (p.velocity - settled) * exp(-drag * age)
    }

    func particle(_ index: Int) -> Particle {
        let s = system, h = Self.hash(index, s.counts.w)
        func r(_ k: UInt32) -> Float { Self.random(h, k + 1) }
        let life = Self.mix(s.life.x, s.life.y, r(0)), cycle = max(life, Self.mix(s.life.z, s.life.w, r(1)))
        let turns: Float = wraps * Self.fract(Float(ScenePhases3D.clockWrap) / cycle) + clock / cycle + r(2)
        let age = Self.fract(turns) * cycle, share = F3(r(3), r(4), r(5)) - F3(repeating: 0.5)
        var start = Self.first(s.box) + share * Self.first(s.boxSize)
        if s.boxSize.w > 0 { (start.x, start.z) = (r(3) * s.boxSize.w, r(5) * s.boxSize.w) }
        let low = Self.first(s.velocityLow), high = Self.first(s.velocityHigh)
        let velocity = low + (high - low) * F3(r(6), r(7), r(8)) + Self.first(s.wind)
        return Particle(hash: h, life: life, age: age, start: start, velocity: velocity, phase: r(9) * 6.2831, landing: nil)
    }

    func landing(_ p: Particle) -> Float? {
        guard heights != nil else { return nil }
        let end = position(p, at: p.life)
        guard end.y < ground(end) else { return nil }
        var low: Float = 0, high = p.life
        for _ in 0..<Self.bisections {
            let middle = (low + high) * 0.5, q = position(p, at: middle)
            if q.y < ground(q) { high = middle } else { low = middle }
        }
        return high
    }

    func forEachCard(_ index: Int, _ body: (ParticleCard3D) -> Void) {
        guard (0..<count).contains(index) else { return }
        var single = system
        single.counts.y = 1
        single.counts.w &+= UInt32(truncatingIfNeeded: index) &* Self.indexHashFactor &* Self.inverseSeedHashFactor
        step.begin(time: time, eye: eye, right: right, up: up)
        step.append(single)
        step.forEachCard(heights: heights) { card, _ in body(card) }
    }
}
