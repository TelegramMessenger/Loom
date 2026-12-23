public struct LoomKeyframeMirrorPlan: Equatable {
    public enum Property: String {
        case transform
        case opacity
        case cornerRadius
        case blur

        public var key: String { LoomKeyframeMirrorSampling.keyPrefix + rawValue }
    }

    public enum Samples: Equatable {
        case numbers([Double])
        case transforms([LoomKeyframeMirrorSampling.TransformSample])

        public var count: Int {
            switch self {
            case let .numbers(values): return values.count
            case let .transforms(values): return values.count
            }
        }
    }

    public struct Track: Equatable {
        public let property: Property
        public let samples: Samples
        public let curveTrack: String?
        public let times: [Double]?
    }

    public enum Fill: Equatable {
        case none
        case before
        case after
        case both
    }

    public struct Begin: Equatable {
        public let since: Double?
        public let delay: Double
    }

    public let tracks: [Track]
    public let duration: Double
    public let repeatCount: Float
    public let autoreverses: Bool
    public let removedWhenDone: Bool
    public let fill: Fill
    public let begin: Begin?
    public let animatesMask: Bool

    private let keyTimes: [Double]?

    public init(_ k: LoomKeyframes, flippedSuperview: Bool, modelOpacity: Double, _ options: LoomKeyframeMirrorOptions) {
        func track(_ property: Property, _ values: [Double]) -> Track {
            Track(property: property, samples: .numbers(values), curveTrack: property.rawValue, times: Self.times(k.times, count: values.count))
        }
        var tracks: [Track] = []
        if let plan = LoomKeyframeMirrorSampling.transformPlan(for: k, flippedSuperview: flippedSuperview) {
            tracks.append(Track(property: .transform, samples: .transforms(plan.samples), curveTrack: plan.track, times: Self.times(plan.times, count: plan.samples.count)))
        }
        if let values = k.values["opacity"] {
            tracks.append(track(.opacity, LoomKeyframeMirrorSampling.clampedOpacities(values, modelOpacity: modelOpacity)))
        }
        if let values = k.values["cornerRadius"] {
            tracks.append(track(.cornerRadius, LoomKeyframeMirrorSampling.clampedCornerRadii(values)))
        }
        if let values = k.values["blur"], options.maximumBlur > 0 {
            tracks.append(track(.blur, LoomKeyframeMirrorSampling.clampedBlurRadii(values, maximumBlur: options.maximumBlur)))
        }
        self.tracks = tracks
        keyTimes = k.times
        duration = LoomKeyframeMirrorSampling.clampedDuration(k.duration, maximum: options.maximumDuration)
        repeatCount = LoomKeyframeMirrorSampling.clampedRepeats(k.repeatCount, maximum: options.maximumRepeats)
        autoreverses = k.autoreverse
        removedWhenDone = repeatCount != .infinity && !options.holdsLastFrame
        let waits = k.delay > 0 || k.since != nil
        begin = waits ? Begin(since: k.since, delay: LoomKeyframeMirrorSampling.clampedDelay(k.delay, maximum: options.maximumDuration)) : nil
        fill = options.holdsLastFrame ? waits ? .both : .after : waits ? .before : .none
        animatesMask = k.values.keys.contains(where: LoomKeyframes.maskTracks.contains)
    }

    public func maskTimes(count: Int) -> [Double]? { Self.times(keyTimes, count: count) }

    private static func times(_ times: [Double]?, count: Int) -> [Double]? { times?.count == count ? times : nil }
}
