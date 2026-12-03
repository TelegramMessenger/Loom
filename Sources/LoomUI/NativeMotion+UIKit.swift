#if os(iOS)
import LoomPlatform

extension LoomNativeMotion {
    static func backingLayer(of view: UIView) -> CALayer? { view.layer }

    static func animate(_ view: UIView, to frame: CGRect, duration: Double, timing: CAMediaTimingFunction) {
        let layer = view.layer
        let from = layer.presentation() ?? layer
        let position = from.position
        let bounds = from.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.frame = frame
        CATransaction.commit()
        for (keyPath, start, end) in [("position", NSValue(point: position), NSValue(point: layer.position)), ("bounds", NSValue(rect: bounds), NSValue(rect: layer.bounds))] {
            let animation = CABasicAnimation(keyPath: keyPath)
            animation.fromValue = start
            animation.toValue = end
            animation.duration = duration
            animation.timingFunction = timing
            layer.add(animation, forKey: keyPath)
        }
    }
}
#endif
