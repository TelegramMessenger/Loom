import LoomCore

final class LoomControlTimeline {
    struct Step {
        var values: [String: Double]?
        var events: [LoomKeyframeEvent] = []
    }

    let keyframes: LoomKeyframes
    let start: Double
    weak var control: AnyObject?
    private let keys: [Double]
    private let segments: [LoomTimingCurve?]
    private var fired = 0
    private var delivered: [String: Double]?
    private(set) var finished = false

    init(_ k: LoomKeyframes, start: Double) {
        keyframes = k
        self.start = start
        let count = k.params.values.map(\.count).max() ?? 2
        keys = k.times.flatMap { $0.count == count ? $0 : nil } ?? (0..<count).map { Double($0) / Double(max(1, count - 1)) }
        let main = LoomControlTimeline.curve(k.timing)
        let own = k.curves.map { $0.map { LoomControlTimeline.curve($0) } }
        segments = (0..<max(1, count - 1)).map { index in
            if let own, !own.isEmpty { return own[min(index, own.count - 1)] }
            return main
        }
    }

    private static func curve(_ timing: LoomTiming) -> LoomTimingCurve? {
        switch timing {
        case .named("linear"), .bezier(0, 0, 1, 1): return nil
        default: return LoomTimingCurve(timing)
        }
    }

    func values(at u: Double) -> [String: Double] {
        var out: [String: Double] = [:]
        for (name, frames) in keyframes.params {
            let times = frames.count == keys.count ? keys : (0..<frames.count).map { Double($0) / Double(max(1, frames.count - 1)) }
            guard u > times[0] else {
                out[name] = frames[0]
                continue
            }
            guard u < times[times.count - 1] else {
                out[name] = frames[frames.count - 1]
                continue
            }
            var index = 0
            while index < times.count - 2, u >= times[index + 1] { index += 1 }
            let span = times[index + 1] - times[index]
            var f = span > 0 ? (u - times[index]) / span : 1
            if let curve = segments[min(index, segments.count - 1)] { f = curve.value(at: f) }
            out[name] = frames[index] + (frames[index + 1] - frames[index]) * f
        }
        return out
    }

    func redeliver() {
        delivered = nil
    }

    func step(at now: Double, reduced: Bool) -> Step {
        let k = keyframes
        let duration = max(0.001, k.duration)
        let cycle = duration * (k.autoreverse ? 2 : 1)
        let total = k.repeatCount == .infinity ? Double.infinity : cycle * Double(max(1, k.repeatCount))
        let elapsed = reduced ? total : now - start + k.offset
        var u: Double
        if elapsed >= total {
            finished = true
            u = k.autoreverse ? 0 : 1
        } else if elapsed <= 0 {
            u = 0
        } else {
            let phase = elapsed.truncatingRemainder(dividingBy: cycle) / duration
            u = phase > 1 ? 2 - phase : phase
        }
        var result = Step()
        if !reduced {
            let pass = min(elapsed, duration) / duration
            while fired < k.events.count, k.events[fired].at <= pass || finished {
                result.events.append(k.events[fired])
                fired += 1
            }
        } else {
            fired = k.events.count
        }
        if !k.params.isEmpty {
            let values = values(at: u)
            if values != delivered {
                delivered = values
                result.values = values
            }
        }
        return result
    }
}
