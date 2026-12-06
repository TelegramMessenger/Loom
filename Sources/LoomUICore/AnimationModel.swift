import Foundation
import LoomGeometry

package protocol LoomAnimatable {
    func interpolated(to other: Self, by fraction: Double) -> Self
    func adding(_ other: Self) -> Self
}

extension Double: LoomAnimatable {
    @inlinable package func interpolated(to other: Double, by fraction: Double) -> Double { self + (other - self) * fraction }
    @inlinable package func adding(_ other: Double) -> Double { self + other }
}

extension CGFloat: LoomAnimatable {
    @inlinable package func interpolated(to other: CGFloat, by fraction: Double) -> CGFloat { self + (other - self) * CGFloat(fraction) }
    @inlinable package func adding(_ other: CGFloat) -> CGFloat { self + other }
}

extension CGPoint: LoomAnimatable {
    @inlinable package func interpolated(to other: CGPoint, by fraction: Double) -> CGPoint {
        CGPoint(x: x.interpolated(to: other.x, by: fraction), y: y.interpolated(to: other.y, by: fraction))
    }
    @inlinable package func adding(_ other: CGPoint) -> CGPoint { CGPoint(x: x + other.x, y: y + other.y) }
}

extension Array: LoomAnimatable where Element: LoomAnimatable {
    package func interpolated(to other: [Element], by fraction: Double) -> [Element] {
        zip(self, other).map { $0.interpolated(to: $1, by: fraction) }
    }
    package func adding(_ other: [Element]) -> [Element] { zip(self, other).map { $0.adding($1) } }
}

extension CGSize: LoomAnimatable {
    @inlinable package func interpolated(to other: CGSize, by fraction: Double) -> CGSize {
        CGSize(width: width.interpolated(to: other.width, by: fraction), height: height.interpolated(to: other.height, by: fraction))
    }
    @inlinable package func adding(_ other: CGSize) -> CGSize { CGSize(width: width + other.width, height: height + other.height) }
}

extension CGRect: LoomAnimatable {
    @inlinable package func interpolated(to other: CGRect, by fraction: Double) -> CGRect {
        CGRect(origin: origin.interpolated(to: other.origin, by: fraction), size: size.interpolated(to: other.size, by: fraction))
    }
    @inlinable package func adding(_ other: CGRect) -> CGRect { CGRect(origin: origin.adding(other.origin), size: size.adding(other.size)) }
}

package struct LoomTimingFunction: Hashable {
    package var x1: Double
    package var y1: Double
    package var x2: Double
    package var y2: Double

    package init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
    }

    package static let linear = LoomTimingFunction(0, 0, 1, 1)
    package static let easeIn = LoomTimingFunction(0.42, 0, 1, 1)
    package static let easeOut = LoomTimingFunction(0, 0, 0.58, 1)
    package static let easeInEaseOut = LoomTimingFunction(0.42, 0, 0.58, 1)
    package static let `default` = LoomTimingFunction(0.25, 0.1, 0.25, 1)

    package static func named(_ name: String) -> LoomTimingFunction {
        switch name {
        case "linear": return .linear
        case "easeIn": return .easeIn
        case "easeOut": return .easeOut
        case "easeInOut", "easeInEaseOut": return .easeInEaseOut
        default: return .default
        }
    }

    package var isLinear: Bool { x1 == y1 && x2 == y2 }

    package func progress(_ x: Double) -> Double {
        guard x > 0 else { return 0 }
        guard x < 1 else { return 1 }
        if isLinear { return x }
        return Self.coordinate(solve(x), y1, y2)
    }

    @inline(__always) private static func coordinate(_ s: Double, _ p1: Double, _ p2: Double) -> Double {
        ((1 + 3 * p1 - 3 * p2) * s + (3 * p2 - 6 * p1)) * s * s + 3 * p1 * s
    }

    @inline(__always) private static func slope(_ s: Double, _ p1: Double, _ p2: Double) -> Double {
        (3 * (1 + 3 * p1 - 3 * p2) * s + 2 * (3 * p2 - 6 * p1)) * s + 3 * p1
    }

    private func solve(_ x: Double) -> Double {
        var s = x
        for _ in 0..<8 {
            let error = Self.coordinate(s, x1, x2) - x
            if abs(error) < 1e-12 { return s }
            let d = Self.slope(s, x1, x2)
            if abs(d) < 1e-9 { break }
            s -= error / d
        }
        var lo = 0.0, hi = 1.0
        s = x
        for _ in 0..<64 {
            let v = Self.coordinate(s, x1, x2)
            if abs(v - x) < 1e-12 { break }
            if v < x { lo = s } else { hi = s }
            s = (lo + hi) / 2
        }
        return s
    }
}

package struct LoomSpringCurve: Hashable {
    package var mass: Double
    package var stiffness: Double
    package var damping: Double
    package var initialVelocity: Double

    package init(mass: Double, stiffness: Double, damping: Double, initialVelocity: Double = 0) {
        self.mass = mass
        self.stiffness = stiffness
        self.damping = damping
        self.initialVelocity = initialVelocity
    }

    package func progress(_ t: Double) -> Double {
        progress(t, allowsOverdamping: false)
    }

    package func progress(_ t: Double, allowsOverdamping: Bool) -> Double {
        guard mass > 0, stiffness > 0 else { return 1 }
        let t = max(0, t)
        let w0 = (stiffness / mass).squareRoot()
        let zeta = damping / (2 * (stiffness * mass).squareRoot())
        if zeta < 1 {
            let wd = w0 * (1 - zeta * zeta).squareRoot()
            return 1 - exp(-zeta * w0 * t) * (cos(wd * t) + (zeta * w0 - initialVelocity) / wd * sin(wd * t))
        }
        if zeta > 1, allowsOverdamping {
            let root = (zeta * zeta - 1).squareRoot()
            let fast = -w0 * (zeta + root)
            let slow = -w0 / (zeta + root)
            let weight = (-initialVelocity - fast) / (slow - fast)
            return 1 - (weight * exp(slow * t) + (1 - weight) * exp(fast * t))
        }
        return 1 - exp(-w0 * t) * (1 + (w0 - initialVelocity) * t)
    }
}

package enum LoomAnimationCurve: Hashable {
    case timing(LoomTimingFunction)
    case spring(LoomSpringCurve)

    package static let linear = LoomAnimationCurve.timing(.linear)

    @inline(__always) package func progress(_ fraction: Double, over duration: Double) -> Double {
        switch self {
        case let .timing(f): return f.progress(fraction)
        case let .spring(s): return s.progress(min(max(fraction, 0), 1) * duration)
        }
    }
}

package struct LoomMediaTiming: Hashable {
    package enum Fill: Hashable {
        case removed
        case backwards
        case forwards
        case both
    }

    package var begin: Double
    package var duration: Double
    package var speed: Double = 1
    package var timeOffset: Double = 0
    package var repeatCount: Double = 0
    package var repeatDuration: Double = 0
    package var autoreverses = false
    package var fill: Fill = .removed
    package var removedOnCompletion = true

    package init(begin: Double, duration: Double) {
        self.begin = begin
        self.duration = duration
    }

    package var activeDuration: Double {
        if repeatDuration > 0 { return repeatDuration }
        return duration * (repeatCount > 0 ? repeatCount : 1) * (autoreverses ? 2 : 1)
    }

    package var end: Double { speed > 0 ? begin + activeDuration / speed : .infinity }

    package func localTime(_ parent: Double) -> Double? {
        guard duration > 0 else { return nil }
        let t = speed == 0 ? 0 : (parent - begin) * speed
        let active = activeDuration
        var atEnd = false
        var clamped = t
        if t < 0 {
            guard fill == .backwards || fill == .both else { return nil }
            clamped = 0
        } else if t >= active {
            guard !removedOnCompletion, fill == .forwards || fill == .both else { return nil }
            clamped = active
            atEnd = true
        }
        return cycled(clamped, atEnd: atEnd)
    }

    package func cycled(_ clamped: Double, atEnd: Bool) -> Double {
        let cycle = autoreverses ? 2 * duration : duration
        var local = (clamped + timeOffset).truncatingRemainder(dividingBy: cycle)
        if local < 0 { local += cycle }
        if atEnd, local == 0, clamped + timeOffset > 0 { local = cycle }
        if autoreverses, local > duration { local = cycle - local }
        return local
    }
}

package struct LoomAnimationModel<Value: LoomAnimatable> {
    package typealias Fill = LoomMediaTiming.Fill

    package var values: [Value]
    package var keyTimes: [Double]?
    package var curves: [LoomAnimationCurve]
    package var timing: LoomMediaTiming
    package var parents: [LoomMediaTiming] = []
    package var overall: LoomTimingFunction?
    package var discrete = false
    package var additive = false
    package var snapsToKeyValues = false

    package var begin: Double { get { timing.begin } set { timing.begin = newValue } }
    package var duration: Double { get { timing.duration } set { timing.duration = newValue } }
    package var fill: Fill { get { timing.fill } set { timing.fill = newValue } }
    package var removedOnCompletion: Bool { get { timing.removedOnCompletion } set { timing.removedOnCompletion = newValue } }
    package var repeatCount: Double { get { timing.repeatCount } set { timing.repeatCount = newValue } }
    package var autoreverses: Bool { get { timing.autoreverses } set { timing.autoreverses = newValue } }

    package init(from: Value, to: Value, curve: LoomAnimationCurve, begin: Double, duration: Double) {
        values = [from, to]
        curves = [curve]
        timing = LoomMediaTiming(begin: begin, duration: duration)
    }

    package init(keyFrames: [Value], keyTimes: [Double]?, curves: [LoomAnimationCurve], begin: Double, duration: Double) {
        values = keyFrames
        self.keyTimes = keyTimes
        self.curves = curves
        timing = LoomMediaTiming(begin: begin, duration: duration)
        snapsToKeyValues = true
    }

    package var activeDuration: Double { timing.activeDuration }

    package var end: Double {
        var e = timing.end
        for p in parents.reversed() {
            guard p.speed > 0 else { return .infinity }
            e = min(p.begin + (e - p.timeOffset) / p.speed, p.end)
        }
        return e
    }

    package func localTime(at time: Double) -> Double? {
        var t = time
        for p in parents {
            guard let local = p.localTime(t) else { return nil }
            t = local
        }
        return timing.localTime(t)
    }

    package func value(at time: Double) -> Value? {
        guard let local = localTime(at: time) else { return nil }
        return value(atLocal: local)
    }

    package func value(atLocal local: Double) -> Value? {
        guard let first = values.first else { return nil }
        let n = values.count
        guard n > 1 else { return first }
        let duration = timing.duration
        var p = min(max(local / duration, 0), 1)
        if let overall { p = overall.progress(p) }
        if discrete { return values[discreteIndex(p, n)] }
        var i = 0
        var t0 = 0.0, t1 = 1.0
        if let k = keyTimes, k.count == n {
            while i < n - 2, p > k[i + 1] { i += 1 }
            t0 = k[i]
            t1 = k[i + 1]
        } else {
            let step = 1 / Double(n - 1)
            i = min(n - 2, Int(p / step))
            t0 = Double(i) * step
            t1 = Double(i + 1) * step
        }
        let span = t1 - t0
        let fraction = span > 0 ? (p - t0) / span : 1
        let curve = curves.isEmpty ? .linear : curves[min(i, curves.count - 1)]
        let progress = curve.progress(fraction, over: span * duration)
        if snapsToKeyValues {
            if abs(progress) < 1e-3 { return values[i] }
            if abs(progress - 1) < 1e-3 { return values[i + 1] }
        }
        return values[i].interpolated(to: values[i + 1], by: progress)
    }

    private func discreteIndex(_ p: Double, _ n: Int) -> Int {
        guard let k = keyTimes, k.count >= n else { return min(n - 1, Int(p * Double(n))) }
        var i = 0
        while i < n - 1, p >= k[i + 1] { i += 1 }
        return i
    }
}

package enum LoomPresentation {
    package static func value<Value: LoomAnimatable>(model: Value, animations: [LoomAnimationModel<Value>], at time: Double) -> Value {
        var v = model
        for a in animations {
            guard let x = a.value(at: time) else { continue }
            v = a.additive ? v.adding(x) : x
        }
        return v
    }
}
