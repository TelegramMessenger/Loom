#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomCoreAnimation
import LoomNavigation

public typealias ContainedViewLayoutTransition = LoomNavigation.ContainedViewLayoutTransition
public typealias LoomStageCurve = LoomNavigation.LoomStageCurve

public extension ContainedViewLayoutTransition {
    func updateAlpha(layer: SimpleLayer, alpha: CGFloat, completion: ((Bool) -> Void)? = nil) {
        let shown = CGFloat(layer.shownOpacity)
        layer.opacity = Float(alpha)
        guard isAnimated, shown != alpha else { return completion?(true) ?? () }
        layer.animateAlpha(from: shown, to: alpha, duration: duration, timingFunction: timingFunction, completion: completion)
    }

    func updateFrame(layer: SimpleLayer, frame: CGRect, completion: ((Bool) -> Void)? = nil) {
        let shown = layer.shownFrame.origin
        layer.frame = frame
        guard isAnimated, shown != frame.origin else { return completion?(true) ?? () }
        layer.animatePosition(from: shown, to: frame.origin, duration: duration, timingFunction: timingFunction, completion: completion)
    }
}
#endif
