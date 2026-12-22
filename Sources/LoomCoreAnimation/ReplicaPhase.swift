public struct ReplicaPhase: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case inactive(untilStart: Double)
        case active(elapsed: Double, cycle: Int, phase: Double, reversed: Bool)
        case finished(phase: Double, reversed: Bool)
    }

    public let duration: Double
    public let delay: Double
    public let repeatCount: Double
    public let autoreverses: Bool
    public let alternatesDirection: Bool

    public init?(
        duration: Double,
        delay: Double = 0,
        repeatCount: Double = 1,
        autoreverses: Bool = false,
        alternatesDirection: Bool = false
    ) {
        guard duration.isFinite, duration > 0, delay.isFinite else { return nil }
        guard !repeatCount.isNaN, repeatCount > 0 else { return nil }
        self.duration = duration
        self.delay = delay
        self.repeatCount = repeatCount
        self.autoreverses = autoreverses
        self.alternatesDirection = alternatesDirection
    }

    public var cycleDuration: Double {
        autoreverses ? duration * 2 : duration
    }

    public var activeDuration: Double {
        cycleDuration * repeatCount
    }

    public func localElapsed(at timestamp: Double, start: Double, copyIndex: Int) -> Double? {
        guard timestamp.isFinite, start.isFinite, copyIndex >= 0 else { return nil }
        let local = timestamp - start - Double(copyIndex) * delay
        return local.isFinite ? local : nil
    }

    public func state(at timestamp: Double, start: Double, copyIndex: Int) -> State? {
        guard let local = localElapsed(at: timestamp, start: start, copyIndex: copyIndex) else { return nil }
        if local < 0 {
            return .inactive(untilStart: -local)
        }
        if local >= activeDuration {
            let whole = repeatCount.rounded(.down)
            let fraction = repeatCount - whole
            let endTime = fraction == 0 ? cycleDuration : fraction * cycleDuration
            let end = directed(cyclePosition(endTime), copyIndex: copyIndex)
            return .finished(phase: end.phase, reversed: end.reversed)
        }

        let cycles = (local / cycleDuration).rounded(.down)
        guard cycles < Double(Int.max) else { return nil }
        var cycle = Int(cycles)
        if cycle > 0, local < cycles * cycleDuration {
            cycle -= 1
        } else if Double(cycle + 1) > cycles, local >= Double(cycle + 1) * cycleDuration {
            cycle += 1
        }
        let time = cycle == 0 ? local : max(0, local - Double(cycle) * cycleDuration)
        let position = directed(cyclePosition(time), copyIndex: copyIndex)
        return .active(elapsed: local, cycle: cycle, phase: position.phase, reversed: position.reversed)
    }

    public static func reversed(_ phase: Double) -> Double {
        1 - phase
    }

    private func cyclePosition(_ time: Double) -> (phase: Double, reversed: Bool) {
        if autoreverses && time > duration {
            return (ReplicaPhase.reversed((time - duration) / duration), true)
        }
        return (min(1, time / duration), false)
    }

    private func directed(_ position: (phase: Double, reversed: Bool), copyIndex: Int) -> (phase: Double, reversed: Bool) {
        guard alternatesDirection, copyIndex % 2 == 1 else { return position }
        return (ReplicaPhase.reversed(position.phase), !position.reversed)
    }
}
