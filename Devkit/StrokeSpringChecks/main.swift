#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#else
import Foundation
#endif

private struct CaseResult {
    let name: String
    var passed = true
    var failures: [String] = []

    mutating func check(_ condition: Bool, _ message: String) {
        if !condition {
            passed = false
            failures.append(message)
        }
    }

    mutating func checkApprox(
        _ actual: Double,
        _ expected: Double,
        tolerance: Double = 1e-9,
        _ label: String
    ) {
        let diff = abs(actual - expected)
        check(
            actual.isFinite && expected.isFinite && diff <= tolerance,
            "\(label): expected \(expected), got \(actual) (diff \(diff), tol \(tolerance))"
        )
    }
}

private func checkRateParity(_ spring: StrokeSpring, duration: Double, result: inout CaseResult, label: String) {
    for step in 0...Int(duration * 60) {
        let t = Double(step) / 60.0
        let t120 = Double(step * 2) / 120.0
        guard let s60 = spring.sample(at: t), let s120 = spring.sample(at: t120) else {
            result.check(false, "\(label): nil sample at t=\(t)")
            return
        }
        result.checkApprox(s60.position, s120.position, tolerance: 1e-12, "\(label) 60/120Hz pos t=\(t)")
        result.checkApprox(s60.velocity, s120.velocity, tolerance: 1e-12, "\(label) 60/120Hz vel t=\(t)")
    }
}

private func checkUnderdamped() -> CaseResult {
    var r = CaseResult(name: "underdamped")
    // m=1, k=25, c=6 -> omega0=5, gamma=3, omegaD=4, x0=1, v0=2
    // x(t) = e^(-3t) * (cos(4t) + 1.25 * sin(4t))
    // v(t) = e^(-3t) * (2 * cos(4t) - 7.75 * sin(4t))
    guard let spring = StrokeSpring(mass: 1, stiffness: 25, damping: 6, displacement: 1, initialVelocity: 2) else {
        r.check(false, "failed to construct valid underdamped spring")
        return r
    }
    r.check(spring.regime == .underdamped, "expected underdamped regime, got \(spring.regime)")

    guard let s0 = spring.sample(at: 0) else {
        r.check(false, "nil sample at t=0")
        return r
    }
    r.checkApprox(s0.position, 1.0, "t=0 position")
    r.checkApprox(s0.velocity, 2.0, "t=0 velocity")

    // Exact peak time: v(t) = 0 => tan(4t) = 2 / 7.75 = 8/31
    let tPeak = atan(8.0 / 31.0) / 4.0
    let ePeak = exp(-3.0 * tPeak)
    let expectedPeakPos = ePeak * (cos(4.0 * tPeak) + 1.25 * sin(4.0 * tPeak))
    guard let sPeak = spring.sample(at: tPeak) else {
        r.check(false, "nil sample at peak")
        return r
    }
    r.checkApprox(sPeak.position, expectedPeakPos, "peak position")
    r.checkApprox(sPeak.velocity, 0.0, tolerance: 1e-11, "peak velocity")
    r.check(sPeak.position > 1.0, "expected overshoot above initial displacement")

    // Late time: t=4.0
    let tLate = 4.0
    let eLate = exp(-3.0 * tLate)
    let expectedLatePos = eLate * (cos(4.0 * tLate) + 1.25 * sin(4.0 * tLate))
    let expectedLateVel = eLate * (2.0 * cos(4.0 * tLate) - 7.75 * sin(4.0 * tLate))
    guard let sLate = spring.sample(at: tLate) else {
        r.check(false, "nil sample at late time")
        return r
    }
    r.checkApprox(sLate.position, expectedLatePos, "late position")
    r.checkApprox(sLate.velocity, expectedLateVel, "late velocity")

    // Opposite overshoot from strong negative velocity
    if let reverse = StrokeSpring(mass: 1, stiffness: 25, damping: 2, displacement: 0, initialVelocity: -10),
       let sQuarter = reverse.sample(at: 0.3) {
        r.check(sQuarter.position < 0, "expected negative overshoot for negative initial velocity")
    } else {
        r.check(false, "failed negative-velocity overshoot check")
    }

    // Undamped harmonic oscillator boundary (damping = 0)
    if let undamped = StrokeSpring(mass: 1, stiffness: 16, damping: 0, displacement: 1, initialVelocity: 0),
       let sHalf = undamped.sample(at: Double.pi / 4.0) {
        r.checkApprox(sHalf.position, -1.0, "undamped half-period position")
        r.checkApprox(sHalf.velocity, 0.0, tolerance: 1e-11, "undamped half-period velocity")
    } else {
        r.check(false, "failed undamped check")
    }

    checkRateParity(spring, duration: 2.0, result: &r, label: "underdamped")
    return r
}

private func checkCritical() -> CaseResult {
    var r = CaseResult(name: "critical")
    // m=1, k=16, c=8 -> omega0=4, gamma=4, x0=1, v0=2
    // x(t) = e^(-4t) * (1 + 6t)
    // v(t) = e^(-4t) * (2 - 24t)
    guard let spring = StrokeSpring(mass: 1, stiffness: 16, damping: 8, displacement: 1, initialVelocity: 2) else {
        r.check(false, "failed to construct valid critical spring")
        return r
    }
    r.check(spring.regime == .critical, "expected critical regime, got \(spring.regime)")

    guard let s0 = spring.sample(at: 0) else {
        r.check(false, "nil sample at t=0")
        return r
    }
    r.checkApprox(s0.position, 1.0, "t=0 position")
    r.checkApprox(s0.velocity, 2.0, "t=0 velocity")

    // Exact peak time: v(t) = 0 => t = 2 / 24 = 1/12
    let tPeak = 1.0 / 12.0
    let expectedPeakPos = exp(-4.0 * tPeak) * (1.0 + 6.0 * tPeak)
    guard let sPeak = spring.sample(at: tPeak) else {
        r.check(false, "nil sample at peak")
        return r
    }
    r.checkApprox(sPeak.position, expectedPeakPos, "peak position")
    r.checkApprox(sPeak.velocity, 0.0, tolerance: 1e-11, "peak velocity")

    // Late time: t=3.0
    let tLate = 3.0
    let eLate = exp(-4.0 * tLate)
    guard let sLate = spring.sample(at: tLate) else {
        r.check(false, "nil sample at late time")
        return r
    }
    r.checkApprox(sLate.position, eLate * (1.0 + 6.0 * tLate), "late position")
    r.checkApprox(sLate.velocity, eLate * (2.0 - 24.0 * tLate), "late velocity")

    // Continuity across critical damping boundary (underdamped <-> critical <-> overdamped)
    let eps = 1e-5
    if let underNear = StrokeSpring(mass: 1, stiffness: 16, damping: 8 - eps, displacement: 1, initialVelocity: 2),
       let overNear = StrokeSpring(mass: 1, stiffness: 16, damping: 8 + eps, displacement: 1, initialVelocity: 2),
       let sCrit = spring.sample(at: 0.25),
       let sUnder = underNear.sample(at: 0.25),
       let sOver = overNear.sample(at: 0.25) {
        r.checkApprox(sUnder.position, sCrit.position, tolerance: 1e-6, "continuity under->critical pos")
        r.checkApprox(sOver.position, sCrit.position, tolerance: 1e-6, "continuity over->critical pos")
        r.checkApprox(sUnder.velocity, sCrit.velocity, tolerance: 1e-5, "continuity under->critical vel")
        r.checkApprox(sOver.velocity, sCrit.velocity, tolerance: 1e-5, "continuity over->critical vel")
    } else {
        r.check(false, "failed continuity check near critical damping")
    }

    checkRateParity(spring, duration: 2.0, result: &r, label: "critical")
    return r
}

private func checkOverdamped() -> CaseResult {
    var r = CaseResult(name: "overdamped")
    // m=1, k=3, c=4 -> r1=-1, r2=-3, x0=1, v0=1
    // c1 = (v0 - r2*x0)/2 = 2, c2 = (r1*x0 - v0)/2 = -1
    // x(t) = 2*e^(-t) - e^(-3t)
    // v(t) = -2*e^(-t) + 3*e^(-3t)
    guard let spring = StrokeSpring(mass: 1, stiffness: 3, damping: 4, displacement: 1, initialVelocity: 1) else {
        r.check(false, "failed to construct valid overdamped spring")
        return r
    }
    r.check(spring.regime == .overdamped, "expected overdamped regime, got \(spring.regime)")

    guard let s0 = spring.sample(at: 0) else {
        r.check(false, "nil sample at t=0")
        return r
    }
    r.checkApprox(s0.position, 1.0, "t=0 position")
    r.checkApprox(s0.velocity, 1.0, "t=0 velocity")

    // Exact peak time: v(t) = 0 => e^(2t) = 3/2 => t = 0.5 * ln(1.5)
    let tPeak = 0.5 * log(1.5)
    let expectedPeakPos = 2.0 * exp(-tPeak) - exp(-3.0 * tPeak)
    guard let sPeak = spring.sample(at: tPeak) else {
        r.check(false, "nil sample at peak")
        return r
    }
    r.checkApprox(sPeak.position, expectedPeakPos, "peak position")
    r.checkApprox(sPeak.velocity, 0.0, tolerance: 1e-11, "peak velocity")

    // Late time: t=5.0
    let tLate = 5.0
    guard let sLate = spring.sample(at: tLate) else {
        r.check(false, "nil sample at late time")
        return r
    }
    r.checkApprox(sLate.position, 2.0 * exp(-tLate) - exp(-3.0 * tLate), "late position")
    r.checkApprox(sLate.velocity, -2.0 * exp(-tLate) + 3.0 * exp(-3.0 * tLate), "late velocity")

    // Very large elapsed time must stay finite and approach 0 without NaN overflow
    if let sHuge = spring.sample(at: 1000.0) {
        r.checkApprox(sHuge.position, 0.0, tolerance: 1e-12, "huge time position")
        r.checkApprox(sHuge.velocity, 0.0, tolerance: 1e-12, "huge time velocity")
    } else {
        r.check(false, "nil sample at large elapsed time")
    }

    checkRateParity(spring, duration: 2.0, result: &r, label: "overdamped")
    return r
}

private func checkInvalid() -> CaseResult {
    var r = CaseResult(name: "invalid")
    r.check(StrokeSpring(mass: 0, stiffness: 10, damping: 1, displacement: 1, initialVelocity: 0) == nil, "zero mass")
    r.check(StrokeSpring(mass: -1, stiffness: 10, damping: 1, displacement: 1, initialVelocity: 0) == nil, "negative mass")
    r.check(StrokeSpring(mass: .nan, stiffness: 10, damping: 1, displacement: 1, initialVelocity: 0) == nil, "NaN mass")
    r.check(StrokeSpring(mass: .infinity, stiffness: 10, damping: 1, displacement: 1, initialVelocity: 0) == nil, "inf mass")

    r.check(StrokeSpring(mass: 1, stiffness: 0, damping: 1, displacement: 1, initialVelocity: 0) == nil, "zero stiffness")
    r.check(StrokeSpring(mass: 1, stiffness: -10, damping: 1, displacement: 1, initialVelocity: 0) == nil, "negative stiffness")
    r.check(StrokeSpring(mass: 1, stiffness: .nan, damping: 1, displacement: 1, initialVelocity: 0) == nil, "NaN stiffness")
    r.check(StrokeSpring(mass: 1, stiffness: .infinity, damping: 1, displacement: 1, initialVelocity: 0) == nil, "inf stiffness")

    r.check(StrokeSpring(mass: 1, stiffness: 10, damping: -0.1, displacement: 1, initialVelocity: 0) == nil, "negative damping")
    r.check(StrokeSpring(mass: 1, stiffness: 10, damping: .nan, displacement: 1, initialVelocity: 0) == nil, "NaN damping")
    r.check(StrokeSpring(mass: 1, stiffness: 10, damping: .infinity, displacement: 1, initialVelocity: 0) == nil, "inf damping")

    r.check(StrokeSpring(mass: 1, stiffness: 10, damping: 1, displacement: .nan, initialVelocity: 0) == nil, "NaN displacement")
    r.check(StrokeSpring(mass: 1, stiffness: 10, damping: 1, displacement: .infinity, initialVelocity: 0) == nil, "inf displacement")
    r.check(StrokeSpring(mass: 1, stiffness: 10, damping: 1, displacement: 1, initialVelocity: .nan) == nil, "NaN velocity")
    r.check(StrokeSpring(mass: 1, stiffness: 10, damping: 1, displacement: 1, initialVelocity: -.infinity) == nil, "inf velocity")

    if let valid = StrokeSpring(mass: 1, stiffness: 10, damping: 2, displacement: 1, initialVelocity: 0) {
        r.check(valid.sample(at: -0.01) == nil, "negative time")
        r.check(valid.sample(at: .nan) == nil, "NaN time")
        r.check(valid.sample(at: .infinity) == nil, "inf time")
    } else {
        r.check(false, "failed to construct valid spring for invalid-time checks")
    }
    return r
}

let requiredCases = ["underdamped", "critical", "overdamped", "invalid"]
private let results = [
    checkUnderdamped(),
    checkCritical(),
    checkOverdamped(),
    checkInvalid()
]

private var byName: [String: CaseResult] = [:]
for res in results {
    byName[res.name] = res
}

var failed = 0
for name in requiredCases {
    guard let res = byName[name] else {
        print("MISSING \(name)")
        failed += 1
        continue
    }
    if res.passed {
        print("PASS \(name)")
    } else {
        print("FAIL \(name)")
        for f in res.failures {
            print("  - \(f)")
        }
        failed += 1
    }
}

print("Summary: \(requiredCases.count - failed)/\(requiredCases.count) required cases passed, \(failed) missing or failing.")
exit(failed == 0 ? 0 : 1)
