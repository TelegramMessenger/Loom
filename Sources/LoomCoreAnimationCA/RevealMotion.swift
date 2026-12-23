import LoomCore
import QuartzCore

public enum LoomRevealMotion {
    public static let key = "reveal"
    public static let duration: Double = 0.35
    public static let far = LoomTiming.bezier(0.5, 1.0 + 0.4 / 3.0, 1.0, 1.0)
    public static let flashName = "loom.reveal.flash"

    public static func spring(_ keyPath: String) -> CASpringAnimation {
        let a = CASpringAnimation(keyPath: keyPath)
        a.mass = 3
        a.stiffness = 1000
        a.damping = 500
        a.initialVelocity = 0
        a.duration = 0.5
        a.timingFunction = CAMediaTimingFunction(name: .linear)
        return a
    }

    public static func position(near: Bool) -> CABasicAnimation {
        guard near else {
            let a = CABasicAnimation(keyPath: "position")
            a.duration = duration
            a.timingFunction = far.function
            return a
        }
        let a = spring("position")
        a.speed = Float(a.duration / duration)
        return a
    }

    public static func flash(frame: CGRect, color: CGColor?, delay: Double, in host: CALayer) -> CALayer {
        let flash = CALayer()
        flash.actions = ["position": NSNull(), "bounds": NSNull(), "opacity": NSNull(), "backgroundColor": NSNull()]
        flash.frame = frame
        flash.backgroundColor = color
        flash.opacity = 0
        flash.zPosition = 999
        flash.name = flashName
        host.addSublayer(flash)
        let a = spring("opacity")
        a.fromValue = 0
        a.toValue = 0.5
        a.autoreverses = true
        a.isRemovedOnCompletion = true
        a.fillMode = .forwards
        if delay > 0 {
            a.beginTime = flash.convertTime(CACurrentMediaTime(), from: nil) + delay
            a.fillMode = .both
        }
        a.delegate = LoomAnimationCompletion { [weak flash] _ in flash?.removeFromSuperlayer() }
        flash.add(a, forKey: "opacity")
        return flash
    }

    public static func pulse(_ layer: CALayer, since: TimeInterval) {
        let a = spring("opacity")
        a.fromValue = layer.presentation()?.opacity ?? layer.opacity
        a.toValue = 0.5
        a.autoreverses = true
        a.beginTime = layer.convertTime(since, from: nil)
        layer.add(a, forKey: flashName)
    }

    public static func removeFlashes(in layer: CALayer) {
        layer.sublayers?.filter { $0.name == flashName }.forEach { $0.removeFromSuperlayer() }
    }
}
