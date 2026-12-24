import Foundation
import LoomCore
import LoomCoreAnimation
import LoomCoreAnimationCA

public typealias LoomStageCurve = CAMediaTimingFunctionName
public typealias LoomStageTiming = CAMediaTimingFunction
typealias LoomStageTransaction = LoomLayerTransactions<CATransaction>

package extension LoomHost {
    var stageOpacity: Float {
        get { hostLayer?.opacity ?? 1 }
        set { hostLayer?.opacity = newValue }
    }

    func moveOnStage(to origin: CGPoint) { appKitView?.setFrameOrigin(origin) }
}

public final class LoomNavigationStage: LoomStageView {
    private static let positionKey = "position"
    private static let opacityKey = "opacity"

    private final class AnimationCompletion: NSObject, CAAnimationDelegate {
        var completion: ((Bool) -> Void)?

        init(_ completion: @escaping (Bool) -> Void) {
            self.completion = completion
        }

        func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
            completion?(flag)
        }
    }

    public var swipeBackUsesDistanceThreshold = false

    public func prepareTransition(to incoming: LoomHost, from outgoing: LoomHost, isPush: Bool, updateHeaders: () -> Void) -> () -> Void {
        guard let incoming = incoming.appKitView else { return {} }
        let outgoing = outgoing.appKitView
        let layer = incoming.layer
        let detached = layer?.superlayer == nil
        let opacity = layer?.opacity ?? 1
        if detached { layer?.opacity = 0 }
        addSubview(incoming, positioned: isPush ? .above : .below, relativeTo: outgoing?.superview === self ? outgoing : nil)
        updateHeaders()
        if detached { CATransaction.flush() }
        return {
            if detached { layer?.opacity = opacity }
        }
    }

    func attach(_ host: LoomHost) {
        if let view = host.appKitView { addSubview(view) }
    }

    func insert(_ host: LoomHost, above: Bool, relativeTo other: LoomHost?) {
        guard let view = host.appKitView else { return }
        addSubview(view, positioned: above ? .above : .below, relativeTo: other?.appKitView)
    }

    func keepHeader(_ header: LoomHost) -> () -> Void {
        guard let view = header.appKitView else { return {} }
        let dismissal = view.layer?.animation(forKey: Self.positionKey)?.delegate as? AnimationCompletion
        dismissal?.completion = nil
        if view.superview !== self { addSubview(view) }
        return {
            guard let dismissal, view.layer?.animation(forKey: Self.positionKey)?.delegate === dismissal else { return }
            view.layer?.removeAnimation(forKey: Self.positionKey)
        }
    }

    func underlay(in page: LoomHost) -> CALayer? {
        guard let host = page.hostLayer else { return nil }
        let underlay = CALayer()
        underlay.frame = CGRect(x: frame.minX, y: -page.frame.minY, width: frame.width, height: frame.height)
        host.insertSublayer(underlay, at: 0)
        return underlay
    }

    public static func dismissHeader(_ view: LoomHost, height: CGFloat, animated: Bool) {
        let motion = headerMotion
        guard animated, motion.duration > 0, let layer = view.hostLayer,
              let travel = LoomHeaderRows.dismissal(top: view.frame.minY, height: height) else {
            view.removeFromSuperview()
            return
        }
        let from = layer.position
        let to = CGPoint(x: from.x, y: from.y - travel)
        let animation = CABasicAnimation(keyPath: "position")
        animation.fromValue = NSValue(point: from)
        animation.toValue = NSValue(point: to)
        animation.duration = motion.duration
        animation.timingFunction = motion.timing
        animation.fillMode = .forwards
        animation.isRemovedOnCompletion = false
        animation.delegate = AnimationCompletion { [weak view] _ in
            view?.removeFromSuperview()
        }
        layer.add(animation, forKey: Self.positionKey)
    }

    public func setPageFrame(_ frame: CGRect, for page: LoomHost, animated: Bool) {
        guard let page = page.appKitView else { return }
        let layer = page.layer
        switch LoomPageFrameChange.step(from: page.frame, to: frame, animated: animated, hasLayer: layer != nil) {
        case .keep:
            return
        case .place:
            layer?.removeAnimation(forKey: "loom.header.position")
            layer?.removeAnimation(forKey: "loom.header.bounds")
            page.frame = frame
        case .animate:
            guard let layer else { return }
            let presentation = layer.presentation() ?? layer
            let y = presentation.position.y
            let bounds = presentation.bounds
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            page.frame = frame
            let change = LoomPageFrameChange(shownY: y, shownBounds: bounds, placedY: layer.position.y, placedBounds: layer.bounds)
            if let y = change.slidesFrom {
                Self.animate(layer, key: "loom.header.position", keyPath: "position.y", from: y, to: layer.position.y, duration: Self.headerMotion.duration, curve: nil, timing: Self.headerMotion.timing)
            }
            if let bounds = change.growsFrom {
                Self.animate(layer, key: "loom.header.bounds", keyPath: "bounds", from: NSValue(rect: bounds), to: NSValue(rect: layer.bounds), duration: Self.headerMotion.duration, curve: nil, timing: Self.headerMotion.timing)
            }
            CATransaction.commit()
        }
    }

    public static func move(_ host: LoomHost, to x: CGFloat, duration: CFTimeInterval, animated: Bool = true, curve: CAMediaTimingFunctionName? = nil, timing: CAMediaTimingFunction? = nil, completion: ((Bool) -> Void)? = nil) {
        guard x.isFinite, let view = host.appKitView else {
            completion?(false)
            return
        }
        let origin = view.frame.origin
        let target = CGPoint(x: x, y: origin.y)
        guard let layer = view.layer else {
            view.setFrameOrigin(target)
            completion?(true)
            return
        }
        let change = LoomStageChange(from: Double(origin.x), to: Double(x), running: layer.animation(forKey: positionKey) != nil,
                                     shown: layer.presentation().map { Double($0.frame.minX) }, duration: duration, animated: animated)
        if case .stop = change { layer.removeAnimation(forKey: positionKey) }
        view.setFrameOrigin(target)
        guard case let .run(plan) = change else {
            completion?(true)
            return
        }
        let offset = CGPoint(x: CGFloat(plan.from - plan.to), y: 0)
        animate(layer, key: positionKey, from: NSValue(point: offset), to: NSValue(point: .zero), duration: plan.duration, curve: curve, timing: timing, additive: true, completion: completion)
    }

    public static func fade(_ view: LoomHost, to value: Float, duration: CFTimeInterval, animated: Bool = true, curve: CAMediaTimingFunctionName? = nil, timing: CAMediaTimingFunction? = nil) {
        guard value.isFinite, let layer = view.hostLayer else { return }
        let target = min(1, max(0, value))
        switch LoomStageChange(from: Double(layer.opacity), to: Double(target), running: layer.animation(forKey: opacityKey) != nil,
                               shown: layer.presentation().map { Double($0.opacity) }, duration: duration, animated: animated) {
        case let .run(plan):
            animate(layer, key: opacityKey, from: Float(plan.from), to: Float(plan.to), duration: plan.duration, curve: curve, timing: timing)
        case .stop:
            layer.removeAnimation(forKey: opacityKey)
        case .keep:
            break
        }
        layer.opacity = target
    }

    private static func animate(_ layer: CALayer, key: String, keyPath: String? = nil, from: Any, to: Any, duration: CFTimeInterval, curve: CAMediaTimingFunctionName?, timing: CAMediaTimingFunction? = nil, additive: Bool = false, completion: ((Bool) -> Void)? = nil) {
        let animation: CABasicAnimation
        if let timing = timing ?? curve.map(CAMediaTimingFunction.init(name:)) {
            animation = CABasicAnimation(keyPath: keyPath ?? key)
            animation.duration = duration
            animation.timingFunction = timing
        } else {
            animation = CASpringAnimation.navigation(keyPath: keyPath ?? key, duration: duration)
        }
        animation.fromValue = from
        animation.toValue = to
        animation.fillMode = .forwards
        animation.delegate = completion.map(AnimationCompletion.init)
        animation.isAdditive = additive
        layer.add(animation, forKey: key)
    }
}

extension CASpringAnimation {
    static func navigation(keyPath: String, duration: TimeInterval) -> CASpringAnimation {
        let plan = NavigationLayout.spring(duration: duration)
        let spring = CASpringAnimation(keyPath: keyPath)
        spring.mass = plan.mass
        spring.stiffness = plan.stiffness
        spring.damping = plan.damping
        spring.initialVelocity = 0
        spring.duration = plan.duration
        spring.speed = plan.speed
        spring.timingFunction = CAMediaTimingFunction(name: .init(rawValue: plan.curve))
        return spring
    }
}

extension LoomModalTransition {
    public struct Settings {
        let reduceMotion: () -> Bool
        let durationScale: () -> Double
        let snapshot: (LoomHost) -> CGImage?
        let configureMask: (CAShapeLayer) -> Void
        let prepareViews: ([LoomHost], () -> Void) -> () -> Void
        let makeDelegate: (@escaping (Bool) -> Void) -> CAAnimationDelegate

        public init(reduceMotion: @escaping () -> Bool, durationScale: @escaping () -> Double,
                    snapshot: @escaping (LoomHost) -> CGImage?, configureMask: @escaping (CAShapeLayer) -> Void,
                    prepareViews: @escaping ([LoomHost], () -> Void) -> () -> Void,
                    makeDelegate: @escaping (@escaping (Bool) -> Void) -> CAAnimationDelegate) {
            self.reduceMotion = reduceMotion
            self.durationScale = durationScale
            self.snapshot = snapshot
            self.configureMask = configureMask
            self.prepareViews = prepareViews
            self.makeDelegate = makeDelegate
        }
    }

    @discardableResult
    public static func open(host: LoomHost, realView: LoomHost?, liveContent: LoomHost?, restoreLiveContent: ((LoomHost) -> Void)? = nil, controlImage: CGImage?, modalImage: CGImage?, backgroundColor: CGColor?, borderWidth: CGFloat = 0, borderColor: CGColor? = nil, cornerRadius: CGFloat, controlCornerRadius: CGFloat, controlCorners: CACornerMask = LoomModalTransition.allCorners, from controlRect: CGRect, to modalRect: CGRect, settings: Settings, completion: @escaping () -> Void) -> LoomModalTransition? {
        run(host: host, realView: realView, liveContent: liveContent, restoreLiveContent: restoreLiveContent, controlImage: controlImage, modalImage: modalImage, backgroundColor: backgroundColor, borderWidth: borderWidth, borderColor: borderColor, cornerRadius: cornerRadius, controlCornerRadius: controlCornerRadius, controlCorners: controlCorners, control: controlRect, modal: modalRect, opening: true, settings: settings, completion: completion)
    }

    @discardableResult
    public static func close(host: LoomHost, realView: LoomHost?, liveContent: LoomHost?, restoreLiveContent: ((LoomHost) -> Void)? = nil, controlImage: CGImage?, modalImage: CGImage?, backgroundColor: CGColor?, borderWidth: CGFloat = 0, borderColor: CGColor? = nil, cornerRadius: CGFloat, controlCornerRadius: CGFloat, controlCorners: CACornerMask = LoomModalTransition.allCorners, to controlRect: CGRect, from modalRect: CGRect, liveControl: (layer: CALayer, host: LoomHost)? = nil, startingFrame: CGRect? = nil, settings: Settings, completion: @escaping () -> Void) -> LoomModalTransition? {
        run(host: host, realView: realView, liveContent: liveContent, restoreLiveContent: restoreLiveContent, controlImage: controlImage, modalImage: modalImage, backgroundColor: backgroundColor, borderWidth: borderWidth, borderColor: borderColor, cornerRadius: cornerRadius, controlCornerRadius: controlCornerRadius, controlCorners: controlCorners, control: controlRect, modal: modalRect, opening: false, liveControl: liveControl, startingFrame: startingFrame, settings: settings, completion: completion)
    }

    private static func run(host: LoomHost, realView: LoomHost?, liveContent: LoomHost?, restoreLiveContent: ((LoomHost) -> Void)?, controlImage: CGImage?, modalImage: CGImage?, backgroundColor: CGColor?, borderWidth: CGFloat, borderColor: CGColor?, cornerRadius: CGFloat, controlCornerRadius: CGFloat, controlCorners: CACornerMask, control: CGRect, modal: CGRect, opening: Bool, liveControl: (layer: CALayer, host: LoomHost)? = nil, startingFrame: CGRect? = nil, settings: Settings, completion: @escaping () -> Void) -> LoomModalTransition? {
        let content = liveContent.flatMap { ModalMorphRun.movesContent(of: $0.frame.size) ? $0 : nil }
        let image = content == nil ? modalImage ?? realView.flatMap(settings.snapshot) : nil
        guard ModalMorphRun.canStart(reducesMotion: settings.reduceMotion(), hasContent: content != nil || image != nil, control: control, modal: modal),
              let views = ModalMorphViews(host: host, modal: modal, realView: realView, content: content, restore: restoreLiveContent, landing: liveControl?.host) else {
            completion()
            return nil
        }
        let skin = Skin(contents: image, controlImage: controlImage, backgroundColor: backgroundColor, borderWidth: borderWidth, borderColor: borderColor, cornerRadius: cornerRadius, controlCornerRadius: controlCornerRadius, controlCorners: controlCorners)
        let transition = LoomModalTransition(views, skin: skin, control: control, opening: opening, landingLayer: liveControl?.layer, settings: settings, completion: completion)
        transition.start(to: modal, from: startingFrame)
        return transition
    }

    public static func displayedBounds(_ view: LoomHost) -> CGRect {
        let bounds = view.bounds
        guard let layer = view.hostLayer else {
            return bounds
        }
        let transform = (layer.presentation() ?? layer).transform
        guard CATransform3DIsAffine(transform) else {
            return bounds
        }
        return ModalMotion.displayedBounds(bounds, layerSize: layer.bounds.size, anchor: layer.anchorPoint, transform: CATransform3DGetAffineTransform(transform))
    }
}

final class ModalMorphViews {
    private struct Home {
        let parent: LoomHost?
        var frame: CGRect
        let unpin: () -> Void
    }

    let bubble: CALayer
    let shadow: CALayer
    let scale: CGFloat
    private let host: LoomHost
    private let bubbleView: LoomHost
    private let shadowView: LoomHost
    private weak var realView: LoomHost?
    private var content: LoomHost?
    private var restore: ((LoomHost) -> Void)?
    private let landing: LoomHost?
    private var home: Home?

    init?(host: LoomHost, modal: CGRect, realView: LoomHost?, content: LoomHost?, restore: ((LoomHost) -> Void)?, landing: LoomHost?) {
        guard let bubble = LoomLayerHost.make(frame: modal), let shadow = LoomLayerHost.make(frame: modal) else { return nil }
        (bubbleView, self.bubble) = bubble
        (shadowView, self.shadow) = shadow
        self.shadow.shadowColor = CGColor(gray: 0, alpha: 1)
        self.host = host
        self.realView = realView
        self.content = content
        self.restore = restore
        self.landing = landing
        scale = host.owningWindow?.backingScaleFactor ?? 2
    }

    var hostLayer: CALayer? { host.hostLayer }
    var contentLayer: CALayer? { content?.hostLayer }
    var contentSize: CGSize? { content?.frame.size }

    func attach(_ control: CALayer, prepare: (([LoomHost], () -> Void) -> () -> Void)?) -> () -> Void {
        let attach = {
            self.host.addHost(self.shadowView)
            self.host.addHost(self.bubbleView)
            self.bubble.addSublayer(control)
        }
        if let prepare { return prepare([shadowView, bubbleView], attach) }
        attach()
        return {}
    }

    func holdContent(_ size: CGSize) {
        guard let content else { return }
        home = Home(parent: content.parentHost, frame: content.frame, unpin: content.pinSize())
        content.frame = CGRect(origin: .zero, size: size)
        bubbleView.addHost(content)
    }

    func resize(to modal: CGRect, contentSize: CGSize) {
        bubbleView.frame = modal
        shadowView.frame = modal
        guard let content else { return }
        content.frame = CGRect(origin: .zero, size: contentSize)
        home?.frame.size = contentSize
        content.layoutNow()
    }

    func returnContent() {
        guard let content, let home else { return }
        home.unpin()
        content.frame = home.frame
        if let restore { restore(content) } else { home.parent?.addHost(content) }
        self.content = nil
        self.home = nil
        restore = nil
    }

    func landing(of control: CGRect) -> ModalMorphLanding? {
        landing.map { ModalMorphLanding(frame: $0.rect(control, from: host), viewport: $0.visibleBounds) }
    }

    func landingPoint(_ center: CGPoint) -> CGPoint { landing?.point(center, from: host) ?? center }

    func hideModal() { realView?.isHidden = true }

    func showModal() { realView?.isHidden = false }

    func remove() {
        bubbleView.removeFromSuperview()
        shadowView.removeFromSuperview()
    }
}
