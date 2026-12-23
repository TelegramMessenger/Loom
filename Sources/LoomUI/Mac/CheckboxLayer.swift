import AppKit
import LoomCore
import LoomGeometry

enum LoomCheckboxMotion {
    static let fadeDuration: CFTimeInterval = LoomCheckboxMotionPlan.fadeDuration
    static let scaleDuration: CFTimeInterval = LoomCheckboxMotionPlan.scaleDuration
    static let mass: CGFloat = LoomCheckboxMotionPlan.mass
    static let stiffness: CGFloat = LoomCheckboxMotionPlan.stiffness
    static let damping: CGFloat = LoomCheckboxMotionPlan.damping
    static let hiddenScale: CGFloat = LoomCheckboxMotionPlan.hiddenScale
    static let settlingDuration: CFTimeInterval = {
        let s = CASpringAnimation()
        s.mass = mass
        s.stiffness = stiffness
        s.damping = damping
        return s.settlingDuration
    }()
    static let easeOut = CAMediaTimingFunction(name: .easeOut)
    static let linear = CAMediaTimingFunction(name: .linear)

    static let fadeIn = fade(from: 0, to: 1)
    static let fadeOut = fade(from: 1, to: 0)
    private struct Pivot: Hashable { let x: CGFloat, y: CGFloat }
    private static var bounces: [Pivot: (in: CASpringAnimation, out: CASpringAnimation)] = [:]

    static func hidden(pivot: CGPoint) -> CATransform3D {
        CATransform3D(LoomCheckboxMotionPlan.hiddenTransform(pivot: pivot))
    }

    static func bounces(pivot: CGPoint) -> (in: CASpringAnimation, out: CASpringAnimation) {
        let key = Pivot(x: pivot.x, y: pivot.y)
        if let b = bounces[key] { return b }
        let h = hidden(pivot: pivot)
        let b = (in: bounce(from: h, to: CATransform3DIdentity), out: bounce(from: CATransform3DIdentity, to: h))
        if LoomCheckboxMotionPlan.shouldResetCache(currentCount: bounces.count) { bounces.removeAll() }
        bounces[key] = b
        return b
    }

    static func fade(from: Float, to: Float) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = to
        a.duration = fadeDuration
        a.timingFunction = easeOut
        return a
    }

    static func bounce(from: CATransform3D, to: CATransform3D) -> CASpringAnimation {
        let a = CASpringAnimation(keyPath: "transform")
        a.mass = mass
        a.stiffness = stiffness
        a.damping = damping
        a.duration = settlingDuration
        a.speed = LoomCheckboxMotionPlan.springSpeed(settlingDuration: settlingDuration)
        a.timingFunction = linear
        a.fromValue = NSValue(caTransform3D: from)
        a.toValue = NSValue(caTransform3D: to)
        return a
    }
}

final class CheckboxLayer: LoomLayer {
    final class Mark: CALayer {
        override func action(forKey event: String) -> CAAction? { NSNull() }
    }

    let mark = Mark()
    private var state = LoomCheckboxState()
    private var hiddenTransform = LoomCheckboxMotion.hidden(pivot: .zero)

    override func commonInit() {
        super.commonInit()
        edgeAntialiasingMask = []
        contentsGravity = .center
        mark.contentsGravity = .center
        mark.opacity = 0
        mark.transform = hiddenTransform
        addSublayer(mark)
    }

    private func image(_ name: String, _ e: Element, theme: LoomTheme) -> (CGImage?, CGFloat) {
        guard !name.isEmpty else { return (nil, contentsScale) }
        if let img = theme.images?(name) { return (img, theme.resolvedImageScale(fallback: contentsScale)) }
        let scale = contentsScale
        let size = bounds.size == .zero ? CGSize(width: 20, height: 20) : bounds.size
        let color = theme.color(e.effectiveForeground, default: "accent")
        let k = ImageLayer.renderKey(name, size: size, color: ImageLayer.colorKey(color), scale: scale, element: e)
        if let cached = ImageLayer.cache.get(k) { return (cached, scale) }
        let img = ImageLayer.render(name, size: size, color: color, scale: scale, weight: k.weight, symbolSize: k.symbolSize, hidesMissingSymbol: k.hidesMissingSymbol)
        ImageLayer.cache.set(k, img)
        return (img, scale)
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        let s = e.style
        let (base, baseScale) = image(s.image, e, theme: theme)
        if contentsScale != baseScale { contentsScale = baseScale }
        contents = base
        let (check, checkScale) = image(s.checkmark, e, theme: theme)
        if mark.contentsScale != checkScale { mark.contentsScale = checkScale }
        mark.contents = check
        let size = check.map { CGSize(width: CGFloat($0.width) / checkScale, height: CGFloat($0.height) / checkScale) } ?? bounds.size
        let p = LoomCheckboxMotionPlan.pivot(imageSize: size, scale: checkScale)
        if state.move(pivot: p) {
            hiddenTransform = LoomCheckboxMotion.hidden(pivot: p)
            if !state.selected && mark.animationKeys() == nil { mark.transform = hiddenTransform }
        }
        layoutContent()
        play(state.configure(s.value != 0, isMoving: isMoving))
    }

    func setSelected(_ on: Bool, animated: Bool) { play(state.select(on, animated: animated, isMoving: isMoving)) }

    private func isMoving() -> Bool {
        (mark.animation(forKey: "opacity") != nil || mark.animation(forKey: "transform") != nil) && mark.presentation() != nil
    }

    private func play(_ motion: LoomCheckboxState.Motion?) {
        guard let motion else { return }
        let target = state.selected ? CATransform3DIdentity : hiddenTransform
        switch motion {
        case .instant:
            mark.removeAllAnimations()
        case .redirect:
            let shown = mark.presentation() ?? mark
            mark.add(LoomCheckboxMotion.fade(from: shown.opacity, to: state.opacity), forKey: "opacity")
            mark.add(LoomCheckboxMotion.bounce(from: shown.transform, to: target), forKey: "transform")
        case .play:
            let bounces = LoomCheckboxMotion.bounces(pivot: state.pivot)
            mark.add(state.selected ? LoomCheckboxMotion.fadeIn : LoomCheckboxMotion.fadeOut, forKey: "opacity")
            mark.add(state.selected ? bounces.in : bounces.out, forKey: "transform")
        }
        mark.opacity = state.opacity
        mark.transform = target
    }

    func reset() {
        state.reset()
        contents = nil
        mark.removeAllAnimations()
        mark.contents = nil
        mark.opacity = 0
        mark.transform = hiddenTransform
    }

    override func layoutContent() {
        let b = CGRect(origin: .zero, size: bounds.size)
        if mark.bounds != b { mark.bounds = b }
        let c = CGPoint(x: b.midX, y: b.midY)
        if mark.position != c { mark.position = c }
    }
}
