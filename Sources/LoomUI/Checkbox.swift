import LoomPlatform
import LoomCore
import LoomGeometry

enum LoomCheckboxMotion {
    static let fadeDuration: CFTimeInterval = 0.2
    static let scaleDuration: CFTimeInterval = 0.3
    static let mass: CGFloat = 5
    static let stiffness: CGFloat = 900
    static let damping: CGFloat = 88
    static let hiddenScale: CGFloat = 0.2
    static let settlingDuration: CFTimeInterval = {
        let s = LoomCASpringAnimation()
        s.mass = mass
        s.stiffness = stiffness
        s.damping = damping
        return s.settlingDuration
    }()
    static let easeOut = LoomCAMediaTimingFunction(name: .easeOut)
    static let linear = LoomCAMediaTimingFunction(name: .linear)

    static let fadeIn = fade(from: 0, to: 1)
    static let fadeOut = fade(from: 1, to: 0)
    private struct Pivot: Hashable { let x: CGFloat, y: CGFloat }
    private static var bounces: [Pivot: (in: LoomCASpringAnimation, out: LoomCASpringAnimation)] = [:]

    static func hidden(pivot: CGPoint) -> CATransform3D {
        var t = CATransform3DMakeTranslation(pivot.x, pivot.y, 0)
        t = CATransform3DScale(t, hiddenScale, hiddenScale, 1)
        return CATransform3DTranslate(t, -pivot.x, -pivot.y, 0)
    }

    static func bounces(pivot: CGPoint) -> (in: LoomCASpringAnimation, out: LoomCASpringAnimation) {
        let key = Pivot(x: pivot.x, y: pivot.y)
        if let b = bounces[key] { return b }
        let h = hidden(pivot: pivot)
        let b = (in: bounce(from: h, to: CATransform3DIdentity), out: bounce(from: CATransform3DIdentity, to: h))
        if bounces.count >= 16 { bounces.removeAll() }
        bounces[key] = b
        return b
    }

    static func fade(from: Float, to: Float) -> LoomCABasicAnimation {
        let a = LoomCABasicAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = to
        a.duration = fadeDuration
        a.timingFunction = easeOut
        return a
    }

    static func bounce(from: CATransform3D, to: CATransform3D) -> LoomCASpringAnimation {
        let a = LoomCASpringAnimation(keyPath: "transform")
        a.mass = mass
        a.stiffness = stiffness
        a.damping = damping
        a.duration = settlingDuration
        a.speed = Float(settlingDuration / scaleDuration)
        a.timingFunction = linear
        a.fromValue = NSValue(caTransform3D: from)
        a.toValue = NSValue(caTransform3D: to)
        return a
    }
}

final class CheckboxLayer: LoomLayer {
    final class Mark: LoomCALayer {
        override func action(forKey event: String) -> LoomCAAction? { NSNull() }
    }

    let mark = Mark()
    private(set) var selected = false
    private var configured = false
    private var pivot = CGPoint.zero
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

    private func image(_ name: String, _ e: Element, theme: LoomTheme) -> (LoomCGImage?, CGFloat) {
        guard !name.isEmpty else { return (nil, contentsScale) }
        if let img = theme.images?(name) { return (img, theme.resolvedImageScale(fallback: contentsScale)) }
        let scale = contentsScale
        let size = bounds.size == .zero ? CGSize(width: 20, height: 20) : bounds.size
        let color = theme.color(e.effectiveForeground, default: "accent")
        let k = ImageLayer.renderKey(name, size: size, color: ImageLayer.colorKey(color), scale: scale)
        if let cached = ImageLayer.cache.get(k) { return (cached, scale) }
        let img = ImageLayer.render(name, size: size, color: color, scale: scale, weight: e.effectiveFont.weight)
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
        let p = CGPoint(x: (size.width / 2 * checkScale).rounded(.down) / checkScale - size.width / 2, y: (size.height / 2 * checkScale).rounded(.down) / checkScale - size.height / 2)
        if p != pivot {
            pivot = p
            hiddenTransform = LoomCheckboxMotion.hidden(pivot: p)
            if !selected && mark.animationKeys() == nil { mark.transform = hiddenTransform }
        }
        layoutContent()
        setSelected(s.value != 0, animated: configured)
        configured = true
    }

    func setSelected(_ on: Bool, animated: Bool) {
        guard on != selected else { return }
        selected = on
        let opacity: Float = on ? 1 : 0
        let target = on ? CATransform3DIdentity : hiddenTransform
        if animated {
            if mark.animation(forKey: "opacity") != nil || mark.animation(forKey: "transform") != nil {
                let shown = (opacity: LoomPresented.opacity(mark), transform: LoomPresented.transform(mark))
                mark.add(LoomCheckboxMotion.fade(from: shown.opacity, to: opacity), forKey: "opacity")
                mark.add(LoomCheckboxMotion.bounce(from: shown.transform, to: target), forKey: "transform")
            } else {
                let b = LoomCheckboxMotion.bounces(pivot: pivot)
                mark.add(on ? LoomCheckboxMotion.fadeIn : LoomCheckboxMotion.fadeOut, forKey: "opacity")
                mark.add(on ? b.in : b.out, forKey: "transform")
            }
        } else {
            mark.removeAllAnimations()
        }
        mark.opacity = opacity
        mark.transform = target
    }

    func reset() {
        configured = false
        selected = false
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
