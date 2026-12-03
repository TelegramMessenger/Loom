#if os(macOS)
import AppKit

extension NSView {
    package func animateFrame(to frame: CGRect, duration: Double, timing: CAMediaTimingFunction = CAMediaTimingFunction(name: .easeOut)) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = timing
            ctx.allowsImplicitAnimation = true
            animator().frame = frame
        }
    }
}
#else
import UIKit

extension UIView {
    package func animateFrame(to frame: CGRect, duration: Double, timing: CAMediaTimingFunction = CAMediaTimingFunction(name: .easeOut)) {
        guard duration > 0 else {
            self.frame = frame
            return
        }
        let from = layer.presentation() ?? layer
        let position = from.position
        let bounds = from.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.frame = frame
        CATransaction.commit()
        for (keyPath, start, end) in [("position", NSValue(cgPoint: position), NSValue(cgPoint: layer.position)), ("bounds", NSValue(cgRect: bounds), NSValue(cgRect: layer.bounds))] {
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
