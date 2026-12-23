import Foundation
import LoomCore

struct VoiceBlobPlayback {
    private(set) var isActive = false
    private(set) var isPending = false
    private(set) var heard: CGFloat = 0
    private(set) var level = LoomVoiceBlobLevel()

    var isPlaying: Bool { isActive && !isPending }

    mutating func hear(_ value: Double, max limit: Double) -> Bool {
        let normalized = LoomVoiceBlobLevel.normalized(value, max: limit)
        guard normalized != heard else { return false }
        heard = normalized
        return true
    }

    mutating func retarget(at now: Double) -> Bool {
        guard isPlaying else { return false }
        level = LoomVoiceBlobLevel(level.current(at: now), to: heard, since: now)
        return true
    }

    mutating func start() {
        isActive = true
        isPending = true
    }

    mutating func flush(at now: Double) -> Bool {
        guard isPending else { return false }
        isPending = false
        level = LoomVoiceBlobLevel(level.value, to: heard, since: now)
        return true
    }

    mutating func stop(at now: Double) -> Bool {
        let played = isPlaying, rest = played ? level.current(at: now) : level.value
        level = LoomVoiceBlobLevel(rest, to: rest, since: now)
        isActive = false
        isPending = false
        return played
    }
}

struct VoiceBlobLevelTrack: Equatable {
    private static let segmentError: [(count: Int, error: CGFloat)] = [(2, 0.082), (3, 0.026), (4, 0.0104), (6, 0.0027), (8, 0.001)]

    let duration: Double
    let levels: [CGFloat]
    let timing: LoomTiming

    init?(_ level: LoomVoiceBlobLevel, configs: [LoomVoiceBlobConfig], size: CGSize) {
        guard let settle = level.settling else { return nil }
        let amplitude = configs.map { ($0.maxScale - $0.minScale) * max(size.width, size.height) }.max() ?? 0
        let reach = abs(level.target - level.value) * amplitude
        let segments = VoiceBlobLevelTrack.segmentError.first { $0.error * reach < 0.05 }?.count ?? 8
        let a = 60 * log(1 / Double(LoomVoiceBlobLevel.decay)) * settle / Double(segments), e = exp(-a)
        duration = settle
        timing = .bezier(1.0 / 3, a / (1 - e) / 3, 2.0 / 3, 1 - a * e / (1 - e) / 3)
        var levels: [CGFloat] = [], k: CGFloat = 1
        for _ in 0 ... segments {
            levels.append(level.value * k + level.target * (1 - k))
            k *= CGFloat(e)
        }
        self.levels = levels
    }
}
