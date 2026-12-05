import Foundation

public enum LoomFrameRateMode: Equatable {
    case auto
    case native
    case fixed(Double)

    package init?(setting: String?) {
        guard let setting = setting?.lowercased() else { return nil }
        switch setting {
        case "auto": self = .auto
        case "native", "max": self = .native
        default:
            guard let rate = Double(setting), rate > 0 else { return nil }
            self = rate >= 120 ? .native : .fixed(rate)
        }
    }

    package func divisor(top: Double) -> Int? {
        switch self {
        case .auto: return nil
        case .native: return 1
        case .fixed(let rate): return min(LoomFramePacer.lowest, max(1, Int((top / rate).rounded())))
        }
    }
}

public struct LoomFrameSample {
    public let timestamp: TimeInterval
    public let target: TimeInterval
    public let start: TimeInterval
    public let end: TimeInterval
    public let nativeRate: Double
    public let divisor: Int
    public var reason = "none"
    public var missedFrames = 0
    public var overrunFrames = 0
    public var overdueFrames = 0
    public var hotFrames = 0
    public var paced = false
    public var capped = false

    package init(timestamp: TimeInterval, target: TimeInterval, start: TimeInterval, end: TimeInterval, nativeRate: Double, divisor: Int) {
        self.timestamp = timestamp
        self.target = target
        self.start = start
        self.end = end
        self.nativeRate = nativeRate
        self.divisor = divisor
    }
}

package struct LoomFramePacer {
    package enum Reason {
        case none
        case projected
        case hot
        case late
        case probe
    }

    package static let lowest = 5
    package static let lateWindow = 64
    package static let lateFrames = 32
    package static let lateShare = 8
    package static let missedGap: TimeInterval = 1.5
    package static let hotLoad = 0.8
    package static let hotWindow: UInt64 = 0xFFFF_FFFF
    package static let hotFrames = 4
    package static let warmup: TimeInterval = 0.125
    package static let warmupFrames = 4
    package static let levelGain = 0.3
    package static let trendGain = 0.1
    package static let peakDecay = 0.9
    package static let outlier = 2.0
    package static let jump = 0.25
    package static let longestFrame: TimeInterval = 0.25
    package static let horizon: TimeInterval = 0.15
    package static let headroomMargin = 0.18
    package static let projectionFloor = 0.5
    package static let projectedFrames = 4
    package static let dwell: TimeInterval = 1
    package static let descent: TimeInterval = 0.25
    package static let recoverySeconds: TimeInterval = 2
    package static let longestRecovery: TimeInterval = 8
    package static let relapse: TimeInterval = 4
    package static let recoveryFrames = 30
    package static let recoveryLoad = 0.55
    package static let recoveryWarmShare = 10
    package static let probeFrames = 16
    package static let staleHistory: TimeInterval = 1

    package private(set) var divisor = 1
    package private(set) var transitions = 0
    package private(set) var reason = Reason.none
    package private(set) var recoveryDelay = LoomFramePacer.recoverySeconds
    package private(set) var level: TimeInterval = 0
    package private(set) var trend: TimeInterval = 0
    package private(set) var peak: TimeInterval = 0
    private var late: UInt64 = 0
    private var missedBits: UInt64 = 0
    private var overrunBits: UInt64 = 0
    private var overdueBits: UInt64 = 0
    private var hot: UInt64 = 0
    private var observed = 0
    private var projectedRun = 0
    private var last: TimeInterval = 0
    private var changedAt = -TimeInterval.infinity
    private var steppedUp = false
    private var warmSince: TimeInterval = 0
    private var recoverySince: TimeInterval = 0
    private var recoveryCount = 0
    private var recoveryWarm = 0
    private var probe = 0

    package init() {}

    package var halved: Bool { divisor > 1 }
    package var lateFrames: Int { late.nonzeroBitCount }
    package var missedFrames: Int { missedBits.nonzeroBitCount }
    package var overrunFrames: Int { overrunBits.nonzeroBitCount }
    package var overdueFrames: Int { overdueBits.nonzeroBitCount }
    package var hotFrames: Int { (hot & LoomFramePacer.hotWindow).nonzeroBitCount }
    package var observedFrames: Int { observed }
    package var probing: Bool { probe > 0 }

    package mutating func resume(at now: TimeInterval) {
        if now - last > LoomFramePacer.staleHistory { forget() }
        last = 0
    }

    package mutating func frame(timestamp: TimeInterval, period: TimeInterval, end: TimeInterval, work: TimeInterval, nativePeriod: TimeInterval) -> Bool {
        let gap = last > 0 ? timestamp - last : 0
        last = timestamp
        let missed = gap > period * LoomFramePacer.missedGap
        let isLate = missed || work > period || end > timestamp + period
        let isHot = work > period * LoomFramePacer.hotLoad
        late = late << 1 | (isLate ? 1 : 0)
        missedBits = missedBits << 1 | (missed ? 1 : 0)
        overrunBits = overrunBits << 1 | (work > period ? 1 : 0)
        overdueBits = overdueBits << 1 | (!missed && work <= period && end > timestamp + period ? 1 : 0)
        hot = hot << 1 | (isHot ? 1 : 0)
        if observed == 0 { warmSince = timestamp }
        if observed < LoomFramePacer.lateWindow { observed += 1 }
        let y = min(work, period * LoomFramePacer.outlier)
        let sample = min(work, LoomFramePacer.longestFrame)
        if observed == 1, level == 0 {
            level = y
            trend = 0
            peak = sample
        } else if abs(y - level - trend) > period * LoomFramePacer.jump {
            level = y
            trend = 0
            peak = max(sample, peak * LoomFramePacer.peakDecay)
        } else {
            let previous = level
            level = previous + trend + LoomFramePacer.levelGain * (y - previous - trend)
            trend += LoomFramePacer.trendGain * (level - previous - trend)
            peak = max(sample, peak * LoomFramePacer.peakDecay)
        }
        if probe > 0 {
            probe -= 1
            if isLate || isHot { return step(to: divisor + 1, at: timestamp, .probe) }
        }
        let floor = period * LoomFramePacer.projectionFloor
        let projected = level + max(0, trend) * (LoomFramePacer.horizon / period)
        let short = projected > period * (1 - LoomFramePacer.headroomMargin)
        projectedRun = short && level > floor && work > floor ? projectedRun + 1 : 0
        let warm = observed >= LoomFramePacer.warmupFrames && timestamp - warmSince >= LoomFramePacer.warmup
        let wait = steppedUp ? LoomFramePacer.dwell : LoomFramePacer.descent
        if divisor < LoomFramePacer.lowest, warm, timestamp - changedAt >= wait {
            let lateShare = observed >= LoomFramePacer.lateFrames && lateFrames * LoomFramePacer.lateShare >= observed
            let why: Reason? = projectedRun >= LoomFramePacer.projectedFrames ? .projected
                : hotFrames >= LoomFramePacer.hotFrames ? .hot
                : lateShare ? .late : nil
            if let why { return step(to: fitting(peak, nativePeriod: nativePeriod), at: timestamp, why) }
        }
        return divisor > 1 ? recover(timestamp: timestamp, missed: missed, work: work, nativePeriod: nativePeriod) : false
    }

    package func fitting(_ demand: TimeInterval, nativePeriod: TimeInterval) -> Int {
        var k = divisor + 1
        while k < LoomFramePacer.lowest, demand > Double(k) * nativePeriod * (1 - LoomFramePacer.headroomMargin) { k += 1 }
        return k
    }

    private mutating func recover(timestamp: TimeInterval, missed: Bool, work: TimeInterval, nativePeriod: TimeInterval) -> Bool {
        let budget = Double(divisor - 1) * nativePeriod
        if missed || work > budget {
            restartRecovery(at: timestamp)
            return false
        }
        recoveryCount += 1
        if work > budget * LoomFramePacer.recoveryLoad { recoveryWarm += 1 }
        guard timestamp - recoverySince >= recoveryDelay, timestamp - changedAt >= LoomFramePacer.dwell,
              recoveryCount >= LoomFramePacer.recoveryFrames else { return false }
        guard recoveryWarm * LoomFramePacer.recoveryWarmShare <= recoveryCount else {
            restartRecovery(at: timestamp)
            return false
        }
        divisor -= 1
        transitions += 1
        reason = .none
        changedAt = timestamp
        steppedUp = true
        forget()
        last = 0
        probe = LoomFramePacer.probeFrames
        restartRecovery(at: timestamp)
        return true
    }

    private mutating func step(to target: Int, at timestamp: TimeInterval, _ why: Reason) -> Bool {
        if steppedUp {
            let relapsed = timestamp - changedAt < LoomFramePacer.relapse
            recoveryDelay = relapsed ? min(LoomFramePacer.longestRecovery, recoveryDelay * 2) : LoomFramePacer.recoverySeconds
        }
        divisor = min(LoomFramePacer.lowest, max(divisor + 1, target))
        transitions += 1
        reason = why
        changedAt = timestamp
        steppedUp = false
        probe = 0
        late = 0
        missedBits = 0
        overrunBits = 0
        overdueBits = 0
        hot = 0
        observed = 0
        trend = 0
        projectedRun = 0
        last = 0
        restartRecovery(at: timestamp)
        return true
    }

    private mutating func forget() {
        late = 0
        missedBits = 0
        overrunBits = 0
        overdueBits = 0
        hot = 0
        observed = 0
        level = 0
        trend = 0
        peak = 0
        projectedRun = 0
    }

    private mutating func restartRecovery(at timestamp: TimeInterval) {
        recoverySince = timestamp
        recoveryCount = 0
        recoveryWarm = 0
    }
}
