public struct StrokeKeyframes: Equatable, Sendable {
    public struct Easing: Equatable, Sendable {
        public let x1: Double
        public let y1: Double
        public let x2: Double
        public let y2: Double

        public init?(x1: Double, y1: Double, x2: Double, y2: Double) {
            guard x1.isFinite, y1.isFinite, x2.isFinite, y2.isFinite else { return nil }
            guard (0...1).contains(x1), (0...1).contains(x2) else { return nil }
            self.x1 = x1
            self.y1 = y1
            self.x2 = x2
            self.y2 = y2
        }

        public static let easeIn = Easing(x1: 0.42, y1: 0, x2: 1, y2: 1)!
        public static let easeOut = Easing(x1: 0, y1: 0, x2: 0.58, y2: 1)!
        public static let easeInOut = Easing(x1: 0.42, y1: 0, x2: 0.58, y2: 1)!

        public func value(at progress: Double) -> Double {
            if progress <= 0 { return 0 }
            if progress >= 1 { return 1 }
            return Easing.bezier(parameter(for: progress), y1, y2)
        }

        private func parameter(for x: Double) -> Double {
            var s = x
            for _ in 0..<8 {
                let error = Easing.bezier(s, x1, x2) - x
                if abs(error) < 1e-12 { return s }
                let slope = Easing.slope(s, x1, x2)
                if abs(slope) < 1e-9 { break }
                s -= error / slope
            }
            var low = 0.0
            var high = 1.0
            s = x
            for _ in 0..<64 {
                let value = Easing.bezier(s, x1, x2)
                if abs(value - x) < 1e-12 { return s }
                if value < x { low = s } else { high = s }
                s = (low + high) / 2
            }
            return s
        }

        private static func bezier(_ s: Double, _ p1: Double, _ p2: Double) -> Double {
            let inverse = 1 - s
            return 3 * inverse * inverse * s * p1 + 3 * inverse * s * s * p2 + s * s * s
        }

        private static func slope(_ s: Double, _ p1: Double, _ p2: Double) -> Double {
            let inverse = 1 - s
            return 3 * inverse * inverse * p1 + 6 * inverse * s * (p2 - p1) + 3 * s * s * (1 - p2)
        }
    }

    public enum Segment: Equatable, Sendable {
        case hold
        case linear
        case eased(Easing)

        func progress(at time: Double, start: Double, end: Double) -> Double {
            switch self {
            case .hold: return time < end ? 0 : 1
            case .linear: return (time - start) / (end - start)
            case .eased(let easing): return easing.value(at: (time - start) / (end - start))
            }
        }
    }

    public let keyTimes: [Double]
    public let values: [Double]
    public let segments: [Segment]

    public init?(keyTimes: [Double], values: [Double], segments: [Segment]) {
        guard keyTimes.count >= 2, values.count == keyTimes.count, segments.count == keyTimes.count - 1 else { return nil }
        guard keyTimes.allSatisfy(\.isFinite), values.allSatisfy(\.isFinite) else { return nil }
        guard keyTimes.first == 0, keyTimes.last == 1 else { return nil }
        for index in 1..<keyTimes.count where keyTimes[index] <= keyTimes[index - 1] {
            return nil
        }
        self.keyTimes = keyTimes
        self.values = values
        self.segments = segments
    }

    public func segmentIndex(at progress: Double) -> Int? {
        guard progress.isFinite else { return nil }
        if progress >= 1 { return segments.count - 1 }
        if progress <= 0 { return 0 }
        var low = 0
        var high = keyTimes.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if keyTimes[middle] <= progress { low = middle } else { high = middle }
        }
        return low
    }

    public func value(at progress: Double) -> Double? {
        guard let index = segmentIndex(at: progress) else { return nil }
        if progress >= 1 { return values[values.count - 1] }
        if progress <= 0 { return values[0] }
        let start = keyTimes[index]
        let end = keyTimes[index + 1]
        let from = values[index]
        let to = values[index + 1]
        let fraction = segments[index].progress(at: progress, start: start, end: end)
        let delta = to - from
        if delta.isFinite { return from + delta * fraction }
        return from * (1 - fraction) + to * fraction
    }
}
