#if os(Windows)
import Foundation
import LoomGeometry
import LoomUICore

extension LoomCoreView {
    package func animateFrame(to frame: CGRect, duration: Double, timing: LoomCAMediaTimingFunction = LoomCAMediaTimingFunction(name: .easeOut)) {
        guard duration > 0 else {
            self.frame = frame
            return
        }
        animateFrame(to: frame) { keyPath, start, end in
            let animation = LoomCABasicAnimation(keyPath: keyPath)
            animation.fromValue = start
            animation.toValue = end
            animation.duration = duration
            animation.timingFunction = timing
            return animation
        }
    }

    package func animateFrame(to frame: CGRect, animation: (String, NSValue, NSValue) -> LoomCAAnimation) {
        guard let layer else { return }
        let from = layer.presentation() ?? layer
        let position = from.position
        let bounds = from.bounds
        self.frame = frame
        layer.add(animation("position", NSValue(point: position), NSValue(point: layer.position)), forKey: "position")
        layer.add(animation("bounds", NSValue(rect: bounds), NSValue(rect: layer.bounds)), forKey: "bounds")
    }
}
#endif
