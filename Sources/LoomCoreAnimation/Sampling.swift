extension LoomScalarTrack {
    public var isValid: Bool {
        guard duration.isFinite, duration > 0 else { return false }
        switch values {
        case let .tween(from, to):
            return from.isFinite && to.isFinite
        case let .keyframes(keys):
            guard keys.first?.at == 0, keys.last?.at == 1 else { return false }
            var previous = -1.0
            for key in keys {
                guard key.at > previous, key.value.isFinite else { return false }
                previous = key.at
            }
            return true
        }
    }

    public func sample(elapsed: Double) -> Double? {
        guard elapsed.isFinite, isValid else { return nil }
        let time = max(0, elapsed)
        let phase: Double
        if repeats {
            let nearest = (time / duration).rounded()
            let atBoundary = nearest < 0x1p53 && nearest * duration == time
            phase = atBoundary ? 0 : time.truncatingRemainder(dividingBy: duration) / duration
        } else {
            phase = min(1, time / duration)
        }
        let t = curve.progress(phase)
        switch values {
        case let .tween(from, to):
            return (1 - t) * from + t * to
        case let .keyframes(keys):
            for i in 1..<keys.count where keys[i].at >= t {
                let a = keys[i - 1], b = keys[i]
                let u = (t - a.at) / (b.at - a.at)
                return (1 - u) * a.value + u * b.value
            }
            return keys.last?.value
        }
    }
}

extension LoomScalarTrack.Curve {
    func progress(_ x: Double) -> Double {
        guard self != .linear, x > 0, x < 1 else { return x }
        let x1 = self == .easeOut ? 0.0 : 0.42
        var low = 0.0, high = 1.0
        for _ in 0..<24 {
            let t = (low + high) * 0.5, u = 1 - t
            let position = 3 * u * t * (u * x1 + t * 0.58) + t * t * t
            if position < x { low = t } else { high = t }
        }
        let t = (low + high) * 0.5
        return t * t * (3 - 2 * t)
    }
}
