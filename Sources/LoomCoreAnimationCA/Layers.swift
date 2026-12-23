import LoomCoreAnimation
import QuartzCore

public enum LoomPlaneLayer {
    public static func make() -> CALayer {
        let layer = CALayer()
        layer.actions = ["bounds": NSNull(), "position": NSNull(), "sublayers": NSNull()]
        return layer
    }
}

private final class Stroke: CAShapeLayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

private final class Replicas: CAReplicatorLayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

public final class LoomCAGradient: CAGradientLayer {
    private var model: LoomStrokeLayer?
    private lazy var stroke = Stroke()

    public override func action(forKey event: String) -> CAAction? { NSNull() }

    public func apply(_ paint: LoomLinearGradient<[CGColor]>) {
        startPoint = paint.start.cgPoint
        endPoint = paint.end.cgPoint
        colors = paint.colors
    }

    public func apply(_ next: LoomStrokeLayer, in transaction: LoomAnimationTransaction, transition: Double? = nil) {
        let previous = model
        guard previous != next else { return }
        model = next
        if previous == nil {
            stroke.fillColor = nil
            stroke.strokeColor = CGColor(gray: 1, alpha: 1)
            stroke.lineCap = .round
            stroke.lineJoin = .round
        }
        if previous == nil || previous?.replicas != next.replicas {
            if previous != nil {
                stroke.removeAllAnimations()
                stroke.removeFromSuperlayer()
                mask = nil
            }
            if let copies = next.replicas {
                let group = Replicas()
                group.instanceCount = copies.count
                group.instanceDelay = copies.delay
                group.instanceTransform = CATransform3DMakeRotation(copies.step, 0, 0, 1)
                group.transform = CATransform3DMakeRotation(copies.rotation, 0, 0, 1)
                group.addSublayer(stroke)
                mask = group
            } else {
                mask = stroke
            }
        }
        if previous?.bounds != next.bounds { frame = next.bounds.cgRect }
        if previous?.bounds != next.bounds || previous?.replicas != next.replicas {
            stroke.frame = next.bounds.cgRect
            if let group = mask as? Replicas {
                group.bounds = next.bounds.cgRect
                group.position = CGPoint(x: next.bounds.midX, y: next.bounds.midY)
            }
        }
        if previous?.stroke.rect != next.stroke.rect {
            stroke.path = CGPath(ellipseIn: next.stroke.rect.cgRect, transform: nil)
        }
        if previous?.stroke.width != next.stroke.width { stroke.lineWidth = next.stroke.width }
        if previous?.end != next.end {
            if let previous, previous.replicas == next.replicas {
                if let transition, transition > 0 {
                    let from = Double(stroke.presentation()?.strokeEnd ?? CGFloat(previous.end))
                    let track = LoomScalarTrack(.strokeEnd, .tween(from, next.end), duration: transition, curve: .easeInOut)
                    transaction.animate(track, on: stroke, key: "strokeEnd")
                } else {
                    stroke.removeAnimation(forKey: "strokeEnd")
                }
            }
            stroke.strokeEnd = next.end
        }
    }

    public func animateMask(_ rotation: LoomScalarTrack, trim: LoomScalarTrack?, in transaction: LoomAnimationTransaction) {
        guard let mask else { return }
        if mask.animation(forKey: "rotation") == nil {
            transaction.animate(rotation, on: mask, key: "rotation")
        }
        if let trim, stroke.animation(forKey: "dash") == nil {
            transaction.animate(trim, on: stroke, key: "dash")
        }
    }
}

extension LoomAnimationTransaction {
    public func commit(_ changes: () -> Void) {
        CATransaction.begin()
        changes()
        CATransaction.commit()
    }

    public func animate(_ track: LoomScalarTrack, on layer: CALayer, key: String, completion: (() -> Void)? = nil) {
        guard track.isValid else {
            completion?()
            return
        }
        let path: String
        switch track.property {
        case .rotation: path = "transform.rotation.z"
        case .opacity: path = "opacity"
        case .strokeStart: path = "strokeStart"
        case .strokeEnd: path = "strokeEnd"
        }
        let animation: CAPropertyAnimation
        switch track.values {
        case let .tween(from, to):
            let basic = CABasicAnimation(keyPath: path)
            basic.fromValue = from
            basic.toValue = to
            animation = basic
        case let .keyframes(keys):
            let frames = CAKeyframeAnimation(keyPath: path)
            frames.keyTimes = keys.map { NSNumber(value: $0.at) }
            frames.values = keys.map { $0.value }
            animation = frames
        }
        let timing: CAMediaTimingFunctionName
        switch track.curve {
        case .linear: timing = .linear
        case .easeOut: timing = .easeOut
        case .easeInOut: timing = .easeInEaseOut
        }
        animation.timingFunction = CAMediaTimingFunction(name: timing)
        animation.duration = track.duration
        if track.repeats { animation.repeatCount = .infinity }
        if let targetTime {
            animation.beginTime = layer.convertTime(targetTime, from: nil)
            animation.fillMode = .backwards
        }
        if let completion {
            commit {
                CATransaction.setCompletionBlock(completion)
                layer.add(animation, forKey: key)
            }
        } else {
            layer.add(animation, forKey: key)
        }
    }
}
