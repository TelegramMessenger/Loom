import LoomCore
import LoomCoreAnimation
import LoomCoreAnimationCA
import QuartzCore

struct LoomSharedEntrances {
    private static let limit = 8
    private var shared: [(track: LoomEntranceTrack, textFade: Double, timing: CAMediaTimingFunction, animation: CAAnimation)] = []

    mutating func animation(for track: LoomEntranceTrack, textFade: Double, timing: CAMediaTimingFunction,
                            make: (LoomEntranceTrack, CAMediaTimingFunction) -> CAAnimation) -> CAAnimation {
        if let known = shared.first(where: { $0.track == track && $0.textFade == textFade && $0.timing == timing }) { return known.animation }
        let made = LoomJoinedFade(track, textFade: textFade).map(Self.sampled) ?? make(track, timing)
        if shared.count == Self.limit { shared.removeFirst() }
        shared.append((track, textFade, timing, made))
        return made
    }

    private static func sampled(_ fade: LoomJoinedFade) -> CAAnimation {
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = fade.values
        animation.duration = fade.seconds
        return animation
    }
}

struct LoomSharedMove {
    static var position = LoomSharedMove("position")
    static var bounds = LoomSharedMove("bounds")

    private let key: String
    private var curve: LoomCurve?
    private var shared: CABasicAnimation?

    private init(_ key: String) { self.key = key }

    mutating func animation(from: Any?, curve: LoomCurve) -> CAAnimation {
        if let shared, self.curve == curve {
            shared.fromValue = from
            return shared
        }
        let made = curve.animation(keyPath: key, from: from)
        self.curve = curve
        shared = made as? CABasicAnimation
        return made
    }
}

struct LoomPaintedCell {
    private let position: CGPoint
    private let bounds: CGRect

    init(_ layer: LoomLayer) {
        let shown = layer.displayed
        position = shown.position
        bounds = shown.bounds
    }

    func place(_ layer: LoomLayer, radius: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.bounds = bounds
        layer.position = position
        layer.cornerRadius = min(radius, min(bounds.width, bounds.height) / 2)
        CATransaction.commit()
    }
}
