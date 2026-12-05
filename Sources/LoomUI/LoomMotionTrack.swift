import Foundation
import LoomCore

public struct LoomMotionTrack {
    enum Shape {
        case curve(LoomCurve.Kind, initialVelocity: Double)
        case keyframes(times: [Double], fractions: [CGFloat])
    }

    public let begin: Double
    public let end: Double
    let duration: Double
    let shape: Shape

    public init?(curve: LoomCurve, begin: Double = 0) {
        guard curve.delay.isFinite else { return nil }
        var duration = curve.duration
        switch curve.kind {
        case .timing:
            break
        case let .bezier(x1, y1, x2, y2):
            guard (0...1).contains(x1), (0...1).contains(x2), y1.isFinite, y2.isFinite else { return nil }
        case let .spring(mass, stiffness, damping, springDuration):
            guard mass.isFinite, mass > 0, stiffness.isFinite, stiffness > 0, damping.isFinite, damping >= 0,
                  springDuration.isFinite, springDuration >= 0, curve.initialVelocity.isFinite else { return nil }
            if springDuration == 0 {
                duration = Self.springSettlingDuration(mass: mass, stiffness: stiffness, damping: damping,
                                                       velocity: curve.initialVelocity)
            }
        }
        let start = begin + max(0, curve.delay)
        self.init(begin: start, duration: duration, shape: .curve(curve.kind, initialVelocity: curve.initialVelocity))
    }

    private static func springSettlingDuration(mass: Double, stiffness: Double, damping: Double, velocity: Double) -> Double {
        let frequency = (stiffness / mass).squareRoot()
        let dampingRatio = damping / (2 * (stiffness * mass).squareRoot())
        let longestDuration = Double(Float.greatestFiniteMagnitude)
        let logTolerance = log(0.001)
        if dampingRatio < 1 {
            let decay = dampingRatio * frequency
            guard decay > 0 else { return longestDuration }
            let oscillation = frequency * (1 - dampingRatio * dampingRatio).squareRoot()
            let logAmplitude = log(hypot(oscillation, decay - velocity)) - log(oscillation)
            return min(longestDuration, (logAmplitude - logTolerance) / decay)
        }

        let slope = frequency - velocity
        let stepsPerSecond = 10.0
        let settlingConfirmationSteps = 11
        func isSettled(atStep step: Double) -> Bool {
            let time = step / stepsPerSecond
            let error = abs(1 + slope * time)
            let logError = error.isInfinite ? log(abs(slope)) + log(time) : log(error)
            return logError - frequency * time <= logTolerance
        }

        func firstSettledStep(after start: Double, through end: Double) -> Double {
            var lower = start
            var upper = end
            while upper - lower > 1 {
                let middle = floor(lower + (upper - lower) / 2)
                guard middle > lower, middle < upper else { break }
                if isSettled(atStep: middle) {
                    upper = middle
                } else {
                    lower = middle
                }
            }
            return upper
        }

        let lastStep = longestDuration * stepsPerSecond
        var lower = 0.0
        if slope < 0 {
            let zeroStep = stepsPerSecond / -slope
            let beforeZero = min(lastStep, floor(zeroStep))
            let afterZero = ceil(zeroStep)
            let entryStep = isSettled(atStep: beforeZero) ? firstSettledStep(after: 0, through: beforeZero) : afterZero
            if entryStep <= lastStep, (0...settlingConfirmationSteps).allSatisfy({ isSettled(atStep: entryStep + Double($0)) }) {
                return entryStep / stepsPerSecond
            }
            lower = min(lastStep, floor(zeroStep + stepsPerSecond / frequency))
        }
        var upper = min(lastStep, max(1, lower * 2))
        while upper < lastStep, !isSettled(atStep: upper) {
            lower = upper
            upper = min(lastStep, upper * 2)
        }
        return firstSettledStep(after: lower, through: upper) / stepsPerSecond
    }

    public init?(begin: Double, end: Double, times: [Double], fractions: [CGFloat]) {
        guard times.count == fractions.count, times.first == 0, times.last == 1,
              fractions.first == 0, fractions.last == 1, fractions.allSatisfy(\.isFinite),
              zip(times, times.dropFirst()).allSatisfy({ $0 < $1 }) else { return nil }
        self.init(begin: begin, duration: end - begin, shape: .keyframes(times: times, fractions: fractions))
    }

    private init?(begin: Double, duration: Double, shape: Shape) {
        let end = begin + duration
        guard begin.isFinite, end.isFinite, end > begin else { return nil }
        self.begin = begin
        self.end = end
        self.duration = duration
        self.shape = shape
    }

    func starting(at time: Double) -> Self? {
        Self(begin: time, duration: duration, shape: shape)
    }

    public func sample(_ time: Double) -> CGFloat {
        guard time > begin else { return 0 }
        guard time < end else { return 1 }
        let elapsed = time - begin
        let fraction = elapsed / duration
        switch shape {
        case let .curve(.timing(name), _):
            switch name {
            case "linear": return CGFloat(fraction)
            case "easeIn": return CGFloat(LoomResidualCurve.bezier(fraction, 0.42, 0, 1, 1))
            case "easeOut": return CGFloat(LoomResidualCurve.bezier(fraction, 0, 0, 0.58, 1))
            case "easeInOut": return CGFloat(LoomResidualCurve.bezier(fraction, 0.42, 0, 0.58, 1))
            default: return CGFloat(LoomResidualCurve.bezier(fraction, 0.25, 0.1, 0.25, 1))
            }
        case let .curve(.bezier(x1, y1, x2, y2), _):
            return CGFloat(LoomResidualCurve.bezier(fraction, x1, y1, x2, y2))
        case let .curve(.spring(mass, stiffness, damping, springDuration), velocity):
            let springTime = springDuration > 0 ? fraction * springDuration : elapsed
            return CGFloat(LoomResidualCurve.spring(mass: mass, stiffness: stiffness, damping: damping,
                                                   initialVelocity: velocity, elapsed: springTime, allowsOverdamping: springDuration > 0))
        case let .keyframes(times, fractions):
            var lower = 0
            var upper = times.count - 1
            while lower + 1 < upper {
                let middle = lower + (upper - lower) / 2
                if times[middle] <= fraction { lower = middle } else { upper = middle }
            }
            let amount = CGFloat((fraction - times[lower]) / (times[upper] - times[lower]))
            return fractions[lower] * (1 - amount) + fractions[upper] * amount
        }
    }
}
