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
        sampleTime(at: timestamp, start: start, copyIndex: copyIndex)?.local
    }

    private func sampleTime(at timestamp: Double, start: Double, copyIndex: Int) -> (local: Double, copyStart: Double?)? {
        guard timestamp.isFinite, start.isFinite, copyIndex >= 0 else { return nil }
        let offset = Double(copyIndex) * delay
        let copyStart = start + offset
        if copyStart != start, timestamp == copyStart { return (0, copyStart) }
        let useCopyStart = copyStart.isFinite && (offset == 0 || abs(offset) >= start.ulp)
        let local = useCopyStart ? timestamp - copyStart : timestamp - start - offset
        guard local.isFinite else { return nil }
        return (local, useCopyStart ? copyStart : nil)
    }

    public func state(at timestamp: Double, start: Double, copyIndex: Int) -> State? {
        guard let (local, copyStart) = sampleTime(at: timestamp, start: start, copyIndex: copyIndex) else { return nil }
        if local < 0 {
            return .inactive(untilStart: -local)
        }

        func since(_ elapsed: Double) -> Double {
            guard let copyStart else { return local - elapsed }
            let boundary = copyStart + elapsed
            return boundary > copyStart && duration >= boundary.ulp ? timestamp - boundary : local - elapsed
        }

        if local > 0, since(activeDuration) >= 0 {
            let fraction = repeatCount - repeatCount.rounded(.down)
            let last = fraction == 0 ? 1 : fraction
            let phase = autoreverses ? 2 * min(last, 1 - last) : last
            let end = directed((phase, autoreverses && last > 0.5), copyIndex: copyIndex)
            return .finished(phase: end.phase, reversed: end.reversed)
        }

        let cycles = (local / cycleDuration).rounded(.down)
        guard cycles < Double(Int.max) else { return nil }
        var cycle = Int(cycles)
        if cycle > 0, since(cycles * cycleDuration) < 0 {
            cycle -= 1
        } else if Double(cycle + 1) > cycles, since(Double(cycle + 1) * cycleDuration) >= 0 {
            cycle += 1
        }
        let cycleTime = cycle == 0 ? local : max(0, since(Double(cycle) * cycleDuration))
        let turn = (Double(cycle) * 2 + 1) * duration
        let sinceTurn = autoreverses && duration >= turn.ulp ? since(turn) : cycleTime - duration
        let phase = autoreverses && sinceTurn >= 0 ? max(0, 1 - sinceTurn / duration) : min(1, cycleTime / duration)
        let position = directed((phase, autoreverses && sinceTurn > 0), copyIndex: copyIndex)
        return .active(elapsed: local, cycle: cycle, phase: position.phase, reversed: position.reversed)
    }

    public static func reversed(_ phase: Double) -> Double {
        1 - phase
    }

    private func directed(_ position: (phase: Double, reversed: Bool), copyIndex: Int) -> (phase: Double, reversed: Bool) {
        guard alternatesDirection, copyIndex % 2 == 1 else { return position }
        return (ReplicaPhase.reversed(position.phase), !position.reversed)
    }
}
