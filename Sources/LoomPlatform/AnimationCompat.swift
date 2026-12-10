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

    package func animateFrame(to frame: CGRect, animation: (String, NSValue, NSValue) -> CAAnimation) {
        wantsLayer = true
        guard let layer else {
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
        layer.add(animation("position", NSValue(point: position), NSValue(point: layer.position)), forKey: "position")
        layer.add(animation("bounds", NSValue(rect: bounds), NSValue(rect: layer.bounds)), forKey: "bounds")
    }
}
#elseif canImport(UIKit)
import UIKit

extension UIView {
    package func animateFrame(to frame: CGRect, duration: Double, timing: CAMediaTimingFunction = CAMediaTimingFunction(name: .easeOut)) {
        guard duration > 0 else {
            self.frame = frame
            return
        }
        animateFrame(to: frame) { keyPath, start, end in
            let animation = CABasicAnimation(keyPath: keyPath)
            animation.fromValue = start
            animation.toValue = end
            animation.duration = duration
            animation.timingFunction = timing
            return animation
        }
    }

    package func animateFrame(to frame: CGRect, animation: (String, NSValue, NSValue) -> CAAnimation) {
        let from = layer.presentation() ?? layer
        let position = from.position
        let size = from.bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.frame = frame
        CATransaction.commit()
        layer.add(animation("position", NSValue(cgPoint: position), NSValue(cgPoint: layer.position)), forKey: "position")
        layer.add(animation("bounds.size", NSValue(cgSize: size), NSValue(cgSize: layer.bounds.size)), forKey: "bounds.size")
    }
}
#endif
