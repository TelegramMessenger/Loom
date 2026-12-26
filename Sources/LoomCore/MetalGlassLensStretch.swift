import Foundation

public struct MetalGlassLensStretchLaw: Sendable {
    public var maxStretch = 4.232306
    public var accelerationScale = 3130.0
    public var velocitySmoothing1 = 0.4372402
    public var velocitySmoothing2 = 0.2328377
    public var accelerationSmoothing = 0.3302751
    public var referenceFrame = 1.0 / 160
    public var stiffness = 200.0
    public var dampingFraction = 0.56
    public var quantum = 1.0 / 300
}

struct MetalGlassLensStretch {
    var law = MetalGlassLensStretchLaw()
    private(set) var active = false
    private(set) var slot = CGSize(width: 1, height: 1)
    private var left = 0.0, right = 1.0
    private var frame = 0.0
    private var u1 = 0.0, u2 = 0.0
    private var v1 = 0.0, v2 = 0.0, a = 0.0
    private var target = 0.0, fraction = 1.0
    private var clockStart: Double?
    private var done = 0
    private var d = 0.0, dv = 0.0, o = 0.0, ov = 0.0
    private var released: (d: MetalGlassSpringValue, o: MetalGlassSpringValue)?

    mutating func start(at t0: Double, position u: Double, slot s: CGRect, grid: MetalGlassSegmentedLens.FrameGrid?) {
        active = true
        released = nil
        slot = s.size
        left = s.minX
        right = s.maxX
        frame = grid?.frame(before: t0) ?? t0
        u1 = u
        u2 = u
        v1 = 0
        v2 = 0
        a = 0
        target = 0
        fraction = right / max(s.width, 1)
        clockStart = nil
        done = 0
        d = 0
        dv = 0
        o = 0
        ov = 0
    }

    mutating func stop() {
        active = false
        released = nil
    }

    private func steps(to t: Double, grid: MetalGlassSegmentedLens.FrameGrid?) -> Int {
        guard let s = clockStart, t > s else { return 0 }
        return grid?.linkSteps(from: s, to: t, rate: (1 / law.quantum).rounded()) ?? Int(((t - s) / law.quantum).rounded(.down))
    }

    private mutating func integrate(_ n: Int) {
        guard n > 0 else { return }
        let h = law.quantum, k = law.stiffness, c = 2 * law.dampingFraction * law.stiffness.squareRoot(), g = target * fraction
        for _ in 0..<n {
            dv += h * (k * (target - d) - c * dv)
            d += h * dv
            ov += h * (k * (g - o) - c * ov)
            o += h * ov
        }
        done += n
    }

    mutating func step(to t: Double, grid: MetalGlassSegmentedLens.FrameGrid?, position: (Double) -> Double?) {
        guard active, released == nil else { return }
        while true {
            let f = grid?.frame(after: frame) ?? frame + law.referenceFrame
            guard f <= t + 1e-9, f > frame else { return }
            integrate(steps(to: f, grid: grid) - done)
            let dt = f - frame
            v1 += ((u1 - u2) / dt - v1) * (1 - pow(1 - law.velocitySmoothing1, dt / law.referenceFrame))
            let before = abs(v2)
            v2 += (v1 - v2) * law.velocitySmoothing2
            a += ((abs(v2) - before) / dt - a) * law.accelerationSmoothing
            target = law.maxStretch * tanh(a / law.accelerationScale)
            if abs(v2) > 1e-9 { fraction = (v2 > 0 ? right : left) / max(slot.width, 1) }
            if clockStart == nil, target != 0 { clockStart = f }
            u2 = u1
            u1 = position(f) ?? u1
            frame = f
        }
    }

    mutating func release(at ts: Double, spring: MetalGlassSpring, quantum: Double = 0, grid: MetalGlassSegmentedLens.FrameGrid?) {
        guard active, released == nil else { return }
        integrate(steps(to: ts, grid: grid) - done)
        var x = MetalGlassSpringValue(d), y = MetalGlassSpringValue(o)
        x.set(d, velocity: dv, at: ts)
        x.retarget(0, spring: spring, at: ts, quantum: quantum)
        y.set(o, velocity: ov, at: ts)
        y.retarget(0, spring: spring, at: ts, quantum: quantum)
        released = (x, y)
    }

    func values(at t: Double, grid: MetalGlassSegmentedLens.FrameGrid?, steps n: ((MetalGlassSpringValue) -> Int?)? = nil) -> (delta: Double, offset: Double) {
        guard active else { return (0, 0) }
        if let r = released { return (r.d.value(at: t, steps: n?(r.d)), r.o.value(at: t, steps: n?(r.o))) }
        var c = self
        c.integrate(steps(to: t, grid: grid) - done)
        return (c.d, c.o)
    }
}
