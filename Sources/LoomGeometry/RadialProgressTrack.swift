import Foundation

public enum RadialProgressCurve {
    case linear, easeOut, easeInOut
    case hermite(CGFloat, CGFloat)

    @inlinable public func callAsFunction(_ t: CGFloat) -> CGFloat {
        switch self {
        case .linear: return t
        case .easeOut: return 1 - pow(1 - t, 3)
        case .easeInOut: return t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
        case let .hermite(a, b):
            let t2 = t * t, t3 = t2 * t
            return (t3 - 2 * t2 + t) * a + (-2 * t3 + 3 * t2) + (t3 - t2) * b
        }
    }
}

public struct RadialProgressTrack {
    public let from: CGFloat
    public let to: CGFloat
    public let start: Double
    public let delay: Double
    public let duration: Double
    public let curve: RadialProgressCurve

    @inlinable public init(from: CGFloat, to: CGFloat, start: Double, delay: Double, duration: Double, curve: RadialProgressCurve) {
        self.from = from
        self.to = to
        self.start = start
        self.delay = delay
        self.duration = duration
        self.curve = curve
    }

    @inlinable public func value(at time: Double) -> CGFloat {
        if time < start + delay { return from }
        if duration <= 0 || isFinished(at: time) { return to }
        let t = min(1, max(0, CGFloat((time - start - delay) / duration)))
        return from + (to - from) * curve(t)
    }

    @inlinable public func isFinished(at time: Double) -> Bool { time >= end }
    @inlinable public var end: Double { start + delay + duration }
}
