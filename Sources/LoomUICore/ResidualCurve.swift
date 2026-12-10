import Foundation
#if canImport(QuartzCore)
import QuartzCore
#endif

package enum LoomResidualCurve {
    package static func progress(_ a: LoomCAAnimation, elapsed: Double) -> Double {
        let speed = a.speed == 0 ? 1 : Double(a.speed)
        let t = max(0, elapsed * speed)
        if let s = a as? LoomCASpringAnimation {
            return t >= s.duration ? 1 : LoomSpringCurve(mass: Double(s.mass), stiffness: Double(s.stiffness), damping: Double(s.damping), initialVelocity: Double(s.initialVelocity)).progress(t)
        }
        guard let b = a as? LoomCABasicAnimation, b.duration > 0 else { return 1 }
        let x = min(max(t / b.duration, 0), 1)
        guard let f = b.timingFunction else { return x }
        return min(max(timing(f).progress(x), 0), 1)
    }

    package static func timing(_ f: LoomCAMediaTimingFunction) -> LoomTimingFunction {
        var c1: [Float] = [0, 0], c2: [Float] = [0, 0]
        f.getControlPoint(at: 1, values: &c1)
        f.getControlPoint(at: 2, values: &c2)
        return LoomTimingFunction(Double(c1[0]), Double(c1[1]), Double(c2[0]), Double(c2[1]))
    }
}
