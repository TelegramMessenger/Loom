import Foundation

public struct LoomKeyframePlaybackTarget<Layer> {
    public let carrier: String
    public let layer: Layer?
    public let flippedParent: Bool
    public let holdsLastFrame: Bool

    public static func play(_ carrier: String, on layer: Layer?, flippedParent: Bool = true) -> LoomKeyframePlaybackTarget {
        LoomKeyframePlaybackTarget(carrier: carrier, layer: layer, flippedParent: flippedParent, holdsLastFrame: false)
    }

    public static func hold(_ carrier: String, on layer: Layer?, flippedParent: Bool = true) -> LoomKeyframePlaybackTarget {
        LoomKeyframePlaybackTarget(carrier: carrier, layer: layer, flippedParent: flippedParent, holdsLastFrame: true)
    }
}

public enum LoomKeyframePlaybackPlan {
    public static func play<Layer>(
        targets: [LoomKeyframePlaybackTarget<Layer>],
        completion: (() -> Void)?,
        handleEvent: () -> Bool,
        mirror: (LoomKeyframePlaybackTarget<Layer>, Layer, (() -> Void)?) -> Bool,
        forgetMirrors: () -> Void
    ) -> Bool {
        guard handleEvent() else {
            completion?()
            return false
        }
        var pending = completion
        var played = false
        for target in targets {
            guard let layer = target.layer else { continue }
            if mirror(target, layer, pending) {
                played = true
                pending = nil
            }
        }
        forgetMirrors()
        pending?()
        return played
    }
}
