import Foundation

package enum LoomResidualCurve {
    package static func spring(mass m: Double, stiffness k: Double, damping c: Double, velocity v0: Double, at t: Double) -> Double {
        guard m > 0, k > 0 else { return 1 }
        let w0 = (k / m).squareRoot()
        let zeta = c / (2 * (k * m).squareRoot())
        return 1 - remaining(omega: w0, damping: zeta, velocity: v0, at: t)
    }

    package static func remaining(omega: Double, damping: Double, velocity: Double = 0, at time: Double) -> Double {
        guard damping < 1 else { return exp(-omega * time) * (1 + (omega - velocity) * time) }
        let turn = omega * (1 - damping * damping).squareRoot()
        return exp(-damping * omega * time) * (cos(turn * time) + (damping * omega - velocity) / turn * sin(turn * time))
    }
}
