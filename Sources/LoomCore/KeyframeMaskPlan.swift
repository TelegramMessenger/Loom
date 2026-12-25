import Foundation

public struct LoomKeyframeMask: Equatable {
    public let rect: CGRect
    public let radius: Double
    public let inverted: Bool
    public let isContinuous: Bool

    public init(rect: CGRect, radius: Double = 0, inverted: Bool = false, isContinuous: Bool = false) {
        self.rect = rect
        self.radius = max(0, min(radius, Double(rect.width) / 2, Double(rect.height) / 2))
        self.inverted = inverted
        self.isContinuous = isContinuous
    }

    public init?(resting k: LoomKeyframes, in layer: CGRect, smooth: Bool) {
        guard k.hasMask else { return nil }
        self.init(k, in: layer, smooth: smooth) { k.values[$0]?.last }
    }

    fileprivate init(_ k: LoomKeyframes, in layer: CGRect, smooth: Bool, _ sample: (String) -> Double?) {
        func value(_ name: String) -> Double? { sample(name).map { LoomKeyframes.bounded($0) } }
        let whole = LoomKeyframes.bounded(layer.size), width = max(0, value("maskWidth") ?? whole.width), height = max(0, value("maskHeight") ?? whole.height)
        let x = Double(layer.minX) + (whole.width - width) / 2 + (value("maskX") ?? 0), y = Double(layer.minY) + (whole.height - height) / 2 + (value("maskY") ?? 0)
        self.init(rect: CGRect(x: x, y: y, width: width, height: height), radius: value("maskRadius") ?? 0, inverted: k.maskInverted, isContinuous: k.maskIsContinuous(on: smooth))
    }
}

public struct LoomKeyframeMaskPlan {
    public struct Track: Equatable {
        public let name: String
        public let path: String
        public let values: [Double]
        public let additive: Bool
    }

    public static let name = "loom.kf.mask"

    public let samples: [String: LoomKeyframeTrack]
    private let frames: LoomKeyframes
    private let layer: CGRect

    public init?(_ k: LoomKeyframes, bounds layer: CGRect = .zero, ySign: Double = 1) {
        guard k.hasMask else { return nil }
        var samples: [String: LoomKeyframeTrack] = [:]
        for name in LoomKeyframes.maskTracks {
            guard let values = k.values[name], !values.isEmpty else { continue }
            let shifts = name == "maskX" || name == "maskY", sign = name == "maskY" ? ySign : 1
            samples[name] = LoomKeyframeTrack(values.map { shifts ? LoomKeyframes.bounded($0) * sign : max(0, LoomKeyframes.bounded($0)) }, in: k, named: name)
        }
        (self.samples, frames, self.layer) = (samples, k, layer)
    }

    public var inverted: Bool { frames.maskInverted }

    public var ring: Double {
        let whole = LoomKeyframes.bounded(layer.size), shifts = ["maskX", "maskY"].flatMap { samples[$0]?.values ?? [] }
        return inverted ? whole.width + whole.height + 2 * (shifts.map(abs).max() ?? 0) : 0
    }

    public var bounds: CGRect {
        let size = shown().rect.size, ring = CGFloat(ring)
        return CGRect(x: 0, y: 0, width: size.width + 2 * ring, height: size.height + 2 * ring)
    }

    public var position: CGPoint {
        let rect = shown().rect
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    public var radius: Double { (samples["maskRadius"]?.values.last ?? 0) + ring }

    public var tracks: [Track] {
        func track(_ name: String, _ path: String, additive: Bool = false, _ value: (_ sample: Double, _ last: Double) -> Double) -> Track? {
            samples[name].map { sampled in
                Track(name: name, path: path, values: sampled.values.map { value($0, sampled.values.last ?? 0) }, additive: additive)
            }
        }
        let ring = ring
        return [
            track("maskWidth", "bounds.size.width") { sample, _ in sample + 2 * ring },
            track("maskHeight", "bounds.size.height") { sample, _ in sample + 2 * ring },
            track("maskRadius", "cornerRadius") { sample, _ in sample + ring },
            track("maskX", "position.x", additive: true) { $0 - $1 },
            track("maskY", "position.y", additive: true) { $0 - $1 },
        ].compactMap { $0 }
    }

    public func isContinuous(on smooth: Bool) -> Bool { frames.maskIsContinuous(on: smooth) }

    public func shown(at progress: Double = .infinity, in frame: CGRect? = nil, smooth: Bool = false) -> LoomKeyframeMask {
        LoomKeyframeMask(frames, in: frame ?? layer, smooth: smooth) { samples[$0]?.value(at: progress) }
    }
}

extension LoomKeyframes {
    public var hasMask: Bool { values.keys.contains(where: Self.maskTracks.contains) }

    fileprivate func maskIsContinuous(on smooth: Bool) -> Bool { maskContinuous || !maskCircular && smooth }

    package static func bounded(_ value: Double, else rest: Double = 0) -> Double { value.isFinite ? min(1e6, max(-1e6, value)) : rest }

    fileprivate static func bounded(_ size: CGSize) -> (width: Double, height: Double) { (bounded(Double(size.width)), bounded(Double(size.height))) }
}
