import Foundation
import QuartzCore

public struct LoomHostedSubviewPressRegion {
    public let rect: CGRect
    public let scale: CGFloat

    public init(rect: CGRect, scale: CGFloat) {
        self.rect = rect
        self.scale = scale
    }
}

final class LoomHostedSubviewPress {
    static let animationKey = "loom.hostedSubviewPress"

    private var region: LoomHostedSubviewPressRegion?
    private var isPressed = false

    var isTracking: Bool { region != nil }

    func begin(at point: CGPoint, in view: LoomView) {
        end(in: view)
        region = view.hostedSubviewPressRegions.first { $0.rect.contains(point) }
        animate(true, in: view)
    }

    func move(to point: CGPoint, in view: LoomView) {
        if let region { animate(region.rect.contains(point), in: view) }
    }

    func end(in view: LoomView) {
        animate(false, in: view)
        region = nil
    }

    private func animate(_ pressed: Bool, in view: LoomView) {
        guard let region, pressed != isPressed else { return }
        isPressed = pressed
        let center = view.convertToLayer(CGPoint(x: region.rect.midX, y: region.rect.midY))
        for subview in view.subviews where region.rect.contains(subview.frame) {
            guard let layer = subview.layer else { continue }
            let target = Self.transform(center: center, anchor: layer.position, scale: region.scale)
            let spring = LoomView.pressSpring(keyPath: "transform", on: pressed)
            spring.fromValue = NSValue(caTransform3D: pressed ? CATransform3DIdentity : target)
            spring.toValue = NSValue(caTransform3D: pressed ? target : CATransform3DIdentity)
            layer.add(spring, forKey: Self.animationKey)
        }
    }

    static func transform(center: CGPoint, anchor: CGPoint, scale: CGFloat) -> CATransform3D {
        let dx = center.x - anchor.x
        let dy = center.y - anchor.y
        return CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(dx, dy, 0), scale, scale, 1), -dx, -dy, 0)
    }
}

extension LoomView {
    static func pressSpring(keyPath: String, on: Bool) -> CASpringAnimation {
        let spring = CASpringAnimation(keyPath: keyPath)
        spring.mass = 5
        spring.stiffness = 900
        spring.damping = 88
        spring.duration = spring.settlingDuration
        spring.timingFunction = CAMediaTimingFunction(name: .linear)
        spring.speed = Float(spring.duration / 0.3)
        spring.isRemovedOnCompletion = !on
        spring.fillMode = .forwards
        return spring
    }
}
