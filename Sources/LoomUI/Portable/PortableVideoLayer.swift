#if LOOM_PORTABLE
import Foundation
import LoomCore

public final class LoomVideoLayer: SimpleLayer {
    public private(set) var affineTransform = CGAffineTransform.identity
    public var onTransformChange: (() -> Void)?

    public var quarterTurns: Int {
        let turns = Int((atan2(affineTransform.b, affineTransform.a) / (.pi / 2)).rounded())
        return (turns % 4 + 4) % 4
    }

    public func setAffineTransform(_ transform: CGAffineTransform) {
        guard transform != affineTransform else { return }
        affineTransform = transform
        onTransformChange?()
    }
}

public enum LoomEffects {
    public static func videoLayer() -> LoomVideoLayer { LoomVideoLayer() }
}
#endif
