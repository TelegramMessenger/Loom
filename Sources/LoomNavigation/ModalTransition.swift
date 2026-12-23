import AppKit
import LoomCore
import LoomCoreAnimation

public final class LoomModalTransition {
    public static let allCorners: CACornerMask = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]

    public struct Settings {
        let reduceMotion: () -> Bool
        let durationScale: () -> Double
        let snapshot: (NSView) -> CGImage?
        let configureMask: (CAShapeLayer) -> Void
        let prepareViews: ([NSView], () -> Void) -> () -> Void
        let makeDelegate: (@escaping (Bool) -> Void) -> CAAnimationDelegate

        public init(reduceMotion: @escaping () -> Bool, durationScale: @escaping () -> Double,
                    snapshot: @escaping (NSView) -> CGImage?, configureMask: @escaping (CAShapeLayer) -> Void,
                    prepareViews: @escaping ([NSView], () -> Void) -> () -> Void,
                    makeDelegate: @escaping (@escaping (Bool) -> Void) -> CAAnimationDelegate) {
            self.reduceMotion = reduceMotion
            self.durationScale = durationScale
            self.snapshot = snapshot
            self.configureMask = configureMask
            self.prepareViews = prepareViews
            self.makeDelegate = makeDelegate
        }
    }

    static let sampleRate = ModalMotion.sampleRate
    public static let maximumDuration = ModalMotion.maximumDuration
    public static let geometryTolerance = ModalMotion.geometryTolerance
    static var shadowRadius: CGFloat { NavigationLayout.metrics.dimension("radius") }

    public struct Spring {
        let omega: Double
        let damping: Double

        public init(omega: Double, damping: Double) {
            self.omega = omega
            self.damping = damping
        }

        private static func preset(_ name: String) -> Spring {
            let pair = NavigationLayout.metrics[name]!.asList!
            return Spring(omega: pair[0].asFiniteDouble!, damping: pair[1].asFiniteDouble!)
        }

        public static var openPosition: Spring { preset("openPosition") }
        public static var openWidth: Spring { preset("openWidth") }
        public static var openHeight: Spring { preset("openHeight") }
        public static var closePosition: Spring { preset("closePosition") }
        public static var closeWidth: Spring { preset("closeWidth") }
        public static var closeHeight: Spring { preset("closeHeight") }

        fileprivate var motion: ModalMotion.Spring {
            ModalMotion.Spring(omega: omega, damping: damping)
        }

        public func remaining(at time: Double) -> CGFloat { motion.remaining(at: time) }
        func remainingVelocity(at time: Double) -> CGFloat { motion.remainingVelocity(at: time) }
        func impulse(at time: Double) -> CGFloat { motion.impulse(at: time) }
        func impulseVelocity(at time: Double) -> CGFloat { motion.impulseVelocity(at: time) }
    }

    public struct Channel {
        let from: CGFloat
        let to: CGFloat
        let spring: Spring
        let tolerance: CGFloat
        let initialVelocity: CGFloat

        public init(from: CGFloat, to: CGFloat, spring: Spring, tolerance: CGFloat, initialVelocity: CGFloat = 0) {
            self.from = from
            self.to = to
            self.spring = spring
            self.tolerance = tolerance
            self.initialVelocity = initialVelocity
        }

        private var motion: ModalMotion.Channel {
            ModalMotion.Channel(from: from, to: to, spring: spring.motion, tolerance: tolerance, initialVelocity: initialVelocity)
        }

        public func value(at time: Double) -> CGFloat { motion.value(at: time) }
        func velocity(at time: Double) -> CGFloat { motion.velocity(at: time) }
        public var settlingTime: Double { motion.settlingTime }
    }

    private static func springs(opening: Bool) -> ModalMotion.Springs {
        if opening {
            return (Spring.openPosition.motion, Spring.openWidth.motion, Spring.openHeight.motion)
        }
        return (Spring.closePosition.motion, Spring.closeWidth.motion, Spring.closeHeight.motion)
    }

    public static func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
        ModalMotion.smoothstep(edge0, edge1, x)
    }

    private let host: NSView
    private let bubbleView: NSView
    private let maskLayer: CAShapeLayer
    private let controlLayer: CALayer
    private weak var realView: NSView?
    private let opening: Bool
    private let control: NSRect
    private let cornerRadius: CGFloat
    private let controlCornerRadius: CGFloat
    private let controlCorners: CACornerMask
    private let hasControl: Bool
    private let liveControl: (layer: CALayer, host: NSView)?
    private let borderWidth: CGFloat
    private let backgroundColor: CGColor?
    private let contentAnchor: CGPoint
    private let settings: Settings
    private let completion: () -> Void
    private var finished = false
    private var autoFinishOnComplete = true
    private var segment: ModalMotion?
    private var generation = 0

    public var isOpening: Bool {
        return self.opening && !self.finished
    }

    public var presentedOpeningFrame: NSRect? {
        guard isOpening else { return nil }
        return bubbleView.layer?.presentation()?.frame ?? control
    }

    private init(host: NSView, bubbleView: NSView, shadowView: NSView, maskLayer: CAShapeLayer, controlLayer: CALayer, realView: NSView?, opening: Bool, control: NSRect, cornerRadius: CGFloat, controlCornerRadius: CGFloat, controlCorners: CACornerMask, hasControl: Bool, liveControl: (layer: CALayer, host: NSView)?, borderWidth: CGFloat, backgroundColor: CGColor?, contentAnchor: CGPoint, settings: Settings, completion: @escaping () -> Void) {
        self.host = host
        self.bubbleView = bubbleView
        self.extraView = shadowView
        self.maskLayer = maskLayer
        self.controlLayer = controlLayer
        self.realView = realView
        self.opening = opening
        self.control = control
        self.cornerRadius = cornerRadius
        self.controlCornerRadius = controlCornerRadius
        self.controlCorners = controlCorners
        self.hasControl = hasControl
        self.liveControl = liveControl
        self.borderWidth = borderWidth
        self.backgroundColor = backgroundColor
        self.contentAnchor = contentAnchor
        self.settings = settings
        self.completion = completion
    }

    @discardableResult
    public static func open(host: NSView, realView: NSView?, liveContent: NSView?, restoreLiveContent: ((NSView) -> Void)? = nil, controlImage: CGImage?, modalImage: CGImage?, backgroundColor: CGColor?, borderWidth: CGFloat = 0, borderColor: CGColor? = nil, cornerRadius: CGFloat, controlCornerRadius: CGFloat, controlCorners: CACornerMask = LoomModalTransition.allCorners, from controlRect: NSRect, to modalRect: NSRect, settings: Settings, completion: @escaping () -> Void) -> LoomModalTransition? {
        return run(host: host, realView: realView, liveContent: liveContent, restoreLiveContent: restoreLiveContent, controlImage: controlImage, modalImage: modalImage, backgroundColor: backgroundColor, borderWidth: borderWidth, borderColor: borderColor, cornerRadius: cornerRadius, controlCornerRadius: controlCornerRadius, controlCorners: controlCorners, control: controlRect, modal: modalRect, opening: true, settings: settings, completion: completion)
    }

    @discardableResult
    public static func close(host: NSView, realView: NSView?, liveContent: NSView?, restoreLiveContent: ((NSView) -> Void)? = nil, controlImage: CGImage?, modalImage: CGImage?, backgroundColor: CGColor?, borderWidth: CGFloat = 0, borderColor: CGColor? = nil, cornerRadius: CGFloat, controlCornerRadius: CGFloat, controlCorners: CACornerMask = LoomModalTransition.allCorners, to controlRect: NSRect, from modalRect: NSRect, liveControl: (layer: CALayer, host: NSView)? = nil, startingFrame: NSRect? = nil, settings: Settings, completion: @escaping () -> Void) -> LoomModalTransition? {
        return run(host: host, realView: realView, liveContent: liveContent, restoreLiveContent: restoreLiveContent, controlImage: controlImage, modalImage: modalImage, backgroundColor: backgroundColor, borderWidth: borderWidth, borderColor: borderColor, cornerRadius: cornerRadius, controlCornerRadius: controlCornerRadius, controlCorners: controlCorners, control: controlRect, modal: modalRect, opening: false, liveControl: liveControl, startingFrame: startingFrame, settings: settings, completion: completion)
    }

    private static func run(host: NSView, realView: NSView?, liveContent: NSView?, restoreLiveContent: ((NSView) -> Void)?, controlImage: CGImage?, modalImage: CGImage?, backgroundColor: CGColor?, borderWidth: CGFloat, borderColor: CGColor?, cornerRadius: CGFloat, controlCornerRadius: CGFloat, controlCorners: CACornerMask, control: NSRect, modal: NSRect, opening: Bool, liveControl: (layer: CALayer, host: NSView)? = nil, startingFrame: NSRect? = nil, settings: Settings, completion: @escaping () -> Void) -> LoomModalTransition? {
        let liveView: NSView? = (liveContent?.frame.width ?? 0) >= 1 && (liveContent?.frame.height ?? 0) >= 1 ? liveContent : nil
        let modalImg = liveView != nil ? nil : (modalImage ?? realView.flatMap(settings.snapshot))
        guard !settings.reduceMotion(), liveView != nil || modalImg != nil, control.width >= 1, control.height >= 1, modal.width >= 1, modal.height >= 1 else {
            completion()
            return nil
        }
        let scale = host.window?.backingScaleFactor ?? 2

        let bubbleView = NSView(frame: modal)
        bubbleView.wantsLayer = true
        guard let bubble = bubbleView.layer else {
            completion()
            return nil
        }
        bubble.masksToBounds = true
        bubble.backgroundColor = backgroundColor
        bubble.borderWidth = borderWidth
        bubble.borderColor = borderColor
        bubble.contents = modalImg
        bubble.contentsGravity = .resizeAspectFill
        bubble.contentsScale = scale
        if #available(macOS 10.15, *) {
            bubble.cornerCurve = .continuous
        }

        let maskLayer = CAShapeLayer()
        maskLayer.anchorPoint = .zero
        maskLayer.position = .zero
        maskLayer.contentsScale = scale
        settings.configureMask(maskLayer)

        let shadowView = NSView(frame: modal)
        shadowView.wantsLayer = true
        guard let shadow = shadowView.layer else {
            completion()
            return nil
        }
        shadow.shadowColor = NSColor.black.cgColor
        shadow.shadowRadius = shadowRadius
        shadow.shadowOffset = .zero

        let controlLayer = CALayer()
        controlLayer.contents = controlImage
        controlLayer.contentsGravity = .resize
        controlLayer.contentsScale = scale
        controlLayer.masksToBounds = true
        controlLayer.zPosition = 1

        let contentSize: CGSize
        let contentAnchor: CGPoint
        if let liveView = liveView {
            contentSize = NSMakeSize(max(1, liveView.frame.width), max(1, liveView.frame.height))
            contentAnchor = liveView.layer?.anchorPoint ?? NSMakePoint(0, 0)
        } else {
            contentSize = NSMakeSize(max(1, modal.width), max(1, modal.height))
            contentAnchor = NSMakePoint(0, 0)
        }

        let transition = LoomModalTransition(host: host, bubbleView: bubbleView, shadowView: shadowView, maskLayer: maskLayer, controlLayer: controlLayer, realView: realView, opening: opening, control: control, cornerRadius: cornerRadius, controlCornerRadius: controlCornerRadius, controlCorners: controlCorners, hasControl: controlImage != nil, liveControl: liveControl, borderWidth: borderWidth, backgroundColor: backgroundColor, contentAnchor: contentAnchor, settings: settings, completion: completion)
        transition.autoFinishOnComplete = opening || liveControl != nil

        let attachBubble = {
            host.addSubview(shadowView)
            host.addSubview(bubbleView)
            bubble.addSublayer(controlLayer)
        }
        let revealBubble: () -> Void
        if liveControl != nil {
            attachBubble()
            revealBubble = {}
        } else {
            revealBubble = settings.prepareViews([shadowView, bubbleView], attachBubble)
        }

        if let liveView = liveView {
            transition.liveContent = liveView
            transition.restoreLiveContent = restoreLiveContent
            transition.liveContentSuperview = liveView.superview
            transition.liveContentFrame = liveView.frame
            transition.liveContentAutoresizing = liveView.autoresizingMask
            liveView.autoresizingMask = []
            liveView.frame = CGRect(origin: .zero, size: contentSize)
            bubbleView.addSubview(liveView)
        }

        let segment = ModalMotion(control: control, modal: modal, opening: opening, startingFrame: startingFrame, springs: springs(opening: opening))
        transition.animate(segment, contentSize: contentSize)
        revealBubble()
        realView?.isHidden = true
        return transition
    }

    public func retarget(to modal: NSRect, contentSize: CGSize) {
        guard self.opening, !self.finished, let segment = self.segment, segment.canRetarget(to: modal) else {
            return
        }
        let next = segment.retargeted(to: modal, at: segmentElapsed(), springs: Self.springs(opening: true))
        self.bubbleView.frame = modal
        self.extraView?.frame = modal
        let size: CGSize
        if let liveView = self.liveContent {
            size = NSMakeSize(max(1, contentSize.width), max(1, contentSize.height))
            liveView.frame = CGRect(origin: .zero, size: size)
            self.liveContentFrame.size = size
            liveView.layoutSubtreeIfNeeded()
        } else {
            size = NSMakeSize(max(1, modal.width), max(1, modal.height))
        }
        self.animate(next, contentSize: size)
    }

    private func segmentElapsed() -> Double {
        guard let bubble = self.bubbleView.layer, let move = bubble.animation(forKey: "modalMorph.position"), move.beginTime > 0 else {
            return 0
        }
        let now = bubble.convertTime(CACurrentMediaTime(), from: nil)
        return ModalMotion.elapsed(now: now, beginTime: move.beginTime, durationScale: settings.durationScale())
    }

    private func animate(_ segment: ModalMotion, contentSize: CGSize) {
        guard let bubble = self.bubbleView.layer, let shadow = self.extraView?.layer else {
            return
        }
        self.segment = segment
        self.generation += 1
        let generation = self.generation
        let control = self.control
        let modal = segment.modal
        let cornerRadius = self.cornerRadius
        let controlCornerRadius = self.controlCornerRadius
        let controlCorners = self.controlCorners
        let perCorner = controlCorners != LoomModalTransition.allCorners
        let hasControl = self.hasControl
        let liveControl = self.liveControl
        let dimLayer = liveControl != nil ? self.host.layer : nil
        let dimColor = dimLayer?.presentation()?.backgroundColor ?? dimLayer?.backgroundColor
        let liveControlFrame = liveControl.map { $0.host.convert(control, from: self.host) } ?? .zero
        let viewport = liveControl?.host.visibleRect ?? .zero
        let visibleLanding = viewport.intersection(liveControlFrame)
        let landingArea = visibleLanding.width * visibleLanding.height
        let borderWidth = self.borderWidth
        let backgroundColor = self.backgroundColor
        let bubbleAnchor = bubble.anchorPoint
        let contentAnchor = self.contentAnchor
        let maskLayer = self.maskLayer
        let controlLayer = self.controlLayer
        let (play, count) = segment.playback(durationScale: settings.durationScale())

        var keyTimes: [NSNumber] = []
        var positions: [Any] = []
        var bounds: [NSValue] = []
        var radii: [Any] = []
        var maskPaths: [Any] = []
        var shadowPaths: [Any] = []
        var shadowOpacities: [Any] = []
        var controlPositions: [Any] = []
        var controlBounds: [Any] = []
        var controlOpacities: [Any] = []
        var liveControlOffsets: [NSValue] = []
        var dimColors: [CGColor] = []
        var contentPositions: [Any] = []
        var contentTransforms: [Any] = []
        var contentOpacities: [Any] = []
        var borderWidths: [Any] = []
        var backgroundColors: [CGColor] = []
        let frames = segment.morphFrames(count: count, contentSize: contentSize, contentAnchor: contentAnchor, hasControl: hasControl,
                                         controlCornerRadius: controlCornerRadius, cornerRadius: cornerRadius,
                                         backgroundAlpha: backgroundColor?.alpha, borderWidth: borderWidth) { fraction, rect in
            keyTimes.append(NSNumber(value: fraction))
            positions.append(NSValue(point: NSMakePoint(rect.minX + bubbleAnchor.x * rect.width, rect.minY + bubbleAnchor.y * rect.height)))
            bounds.append(NSValue(rect: CGRect(origin: .zero, size: rect.size)))
            guard let liveControl else { return nil }
            let center = liveControl.host.convert(NSMakePoint(rect.midX, rect.midY), from: self.host)
            let offset = NSMakePoint(center.x - liveControlFrame.midX, center.y - liveControlFrame.midY)
            liveControlOffsets.append(NSValue(point: offset))
            let visible = viewport.intersection(liveControlFrame.offsetBy(dx: offset.x, dy: offset.y))
            return landingArea > 0 ? visible.width * visible.height / landingArea : 1
        }
        for (index, value) in frames.enumerated() {
            guard case let .record(frame) = value else { preconditionFailure() }
            let boundsRect = bounds[index].rectValue
            let width = boundsRect.width
            let height = boundsRect.height
            let radius = frame.dimension("radius")
            let paperAlpha = frame.dimension("paper")
            if let dimColor {
                dimColors.append(dimColor.copy(alpha: dimColor.alpha * frame.dimension("dim")) ?? dimColor)
            }
            let controlWidth = min(control.width, width)
            let controlHeight = min(control.height, height)
            if perCorner {
                let square = frame.dimension("square")
                let bottomLeft = controlCorners.contains(.layerMinXMinYCorner) ? radius : square
                let bottomRight = controlCorners.contains(.layerMaxXMinYCorner) ? radius : square
                let topRight = controlCorners.contains(.layerMaxXMaxYCorner) ? radius : square
                let topLeft = controlCorners.contains(.layerMinXMaxYCorner) ? radius : square
                let path = LoomModalTransition.cornerPath(boundsRect, bottomLeft: bottomLeft, bottomRight: bottomRight, topRight: topRight, topLeft: topLeft)
                maskPaths.append(path)
                shadowPaths.append(path)
            } else {
                radii.append(NSNumber(value: Double(radius)))
                shadowPaths.append(CGPath(roundedRect: boundsRect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            }
            shadowOpacities.append(NSNumber(value: Double(frame.dimension("shadow"))))
            borderWidths.append(NSNumber(value: Double(frame.dimension("border"))))
            if let backgroundColor {
                backgroundColors.append(backgroundColor.copy(alpha: backgroundColor.alpha * paperAlpha) ?? backgroundColor)
            }
            controlPositions.append(NSValue(point: NSMakePoint(width / 2, height / 2)))
            controlBounds.append(NSValue(rect: NSMakeRect(0, 0, controlWidth, controlHeight)))
            controlOpacities.append(NSNumber(value: Double(frame.dimension("control"))))
            contentOpacities.append(NSNumber(value: Double(frame.dimension("alpha"))))
            let contentScale = frame.dimension("scale")
            contentPositions.append(NSValue(point: NSMakePoint(frame.dimension("x"), frame.dimension("y"))))
            contentTransforms.append(NSValue(caTransform3D: CATransform3DMakeScale(contentScale, contentScale, 1)))
        }

        let contentLayer = self.liveContent?.layer
        let end = self.opening ? modal : control
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bubble.position = (positions.last as? NSValue)?.pointValue ?? NSMakePoint(end.midX, end.midY)
        bubble.bounds = bounds.last?.rectValue ?? NSMakeRect(0, 0, end.width, end.height)
        if perCorner {
            bubble.cornerRadius = 0
            maskLayer.bounds = bounds.last?.rectValue ?? NSMakeRect(0, 0, end.width, end.height)
            maskLayer.path = maskPaths.last.map { $0 as! CGPath }
            bubble.mask = maskLayer
        } else {
            bubble.cornerRadius = CGFloat((radii.last as? NSNumber)?.doubleValue ?? 0)
        }
        bubble.borderWidth = CGFloat((borderWidths.last as? NSNumber)?.doubleValue ?? 0)
        bubble.backgroundColor = backgroundColors.last ?? backgroundColor
        shadow.position = bubble.position
        shadow.bounds = bubble.bounds
        shadow.shadowPath = shadowPaths.last.map { $0 as! CGPath }
        shadow.shadowOpacity = (shadowOpacities.last as? NSNumber)?.floatValue ?? 0
        controlLayer.position = (controlPositions.last as? NSValue)?.pointValue ?? .zero
        controlLayer.bounds = (controlBounds.last as? NSValue)?.rectValue ?? .zero
        controlLayer.opacity = (controlOpacities.last as? NSNumber)?.floatValue ?? 0
        if let contentLayer = contentLayer {
            contentLayer.position = (contentPositions.last as? NSValue)?.pointValue ?? .zero
            contentLayer.transform = (contentTransforms.last as? NSValue)?.caTransform3DValue ?? CATransform3DIdentity
            contentLayer.opacity = (contentOpacities.last as? NSNumber)?.floatValue ?? 1
        }
        CATransaction.commit()

        if let liveControl {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let travel = Self.keyframe("position", liveControlOffsets, keyTimes, play)
            travel.isAdditive = true
            liveControl.layer.add(travel, forKey: "modalMorph.liveControl")
            liveControl.layer.isHidden = false
            if let dimLayer, let finalColor = dimColors.last {
                dimLayer.backgroundColor = finalColor
                dimLayer.add(Self.keyframe("backgroundColor", dimColors, keyTimes, play), forKey: "modalMorph.dim")
            }
            CATransaction.commit()
        }

        let completion = self.completion
        let move = LoomModalTransition.keyframe("position", positions, keyTimes, play)
        move.delegate = settings.makeDelegate({ [weak self] _ in
            if let self = self {
                guard self.generation == generation else {
                    return
                }
                if self.autoFinishOnComplete {
                    self.finish()
                }
            }
            completion()
        })
        bubble.add(move, forKey: "modalMorph.position")
        bubble.add(LoomModalTransition.keyframe("bounds", bounds, keyTimes, play), forKey: "modalMorph.bounds")
        if perCorner {
            maskLayer.add(LoomModalTransition.keyframe("path", maskPaths, keyTimes, play), forKey: "modalMorph.maskPath")
            maskLayer.add(LoomModalTransition.keyframe("bounds", bounds, keyTimes, play), forKey: "modalMorph.bounds")
        } else {
            bubble.add(LoomModalTransition.keyframe("cornerRadius", radii, keyTimes, play), forKey: "modalMorph.cornerRadius")
        }
        bubble.add(LoomModalTransition.keyframe("borderWidth", borderWidths, keyTimes, play), forKey: "modalMorph.borderWidth")
        if !backgroundColors.isEmpty {
            bubble.add(LoomModalTransition.keyframe("backgroundColor", backgroundColors, keyTimes, play), forKey: "modalMorph.backgroundColor")
        }
        shadow.add(LoomModalTransition.keyframe("position", positions, keyTimes, play), forKey: "modalMorph.position")
        shadow.add(LoomModalTransition.keyframe("bounds", bounds, keyTimes, play), forKey: "modalMorph.bounds")
        shadow.add(LoomModalTransition.keyframe("shadowPath", shadowPaths, keyTimes, play), forKey: "modalMorph.shadowPath")
        shadow.add(LoomModalTransition.keyframe("shadowOpacity", shadowOpacities, keyTimes, play), forKey: "modalMorph.shadowOpacity")
        if hasControl {
            controlLayer.add(LoomModalTransition.keyframe("position", controlPositions, keyTimes, play), forKey: "modalMorph.position")
            controlLayer.add(LoomModalTransition.keyframe("bounds", controlBounds, keyTimes, play), forKey: "modalMorph.bounds")
            controlLayer.add(LoomModalTransition.keyframe("opacity", controlOpacities, keyTimes, play), forKey: "modalMorph.opacity")
        }
        if let contentLayer = contentLayer {
            contentLayer.add(LoomModalTransition.keyframe("position", contentPositions, keyTimes, play), forKey: "modalMorph.position")
            contentLayer.add(LoomModalTransition.keyframe("transform", contentTransforms, keyTimes, play), forKey: "modalMorph.transform")
            contentLayer.add(LoomModalTransition.keyframe("opacity", contentOpacities, keyTimes, play), forKey: "modalMorph.opacity")
        }
    }

    private var extraView: NSView?
    private var liveContent: NSView?
    private var restoreLiveContent: ((NSView) -> Void)?
    private var liveContentSuperview: NSView?
    private var liveContentFrame: NSRect = .zero
    private var liveContentAutoresizing: NSView.AutoresizingMask = []

    public static func displayedBounds(_ view: NSView) -> NSRect {
        let bounds = view.bounds
        guard let layer = view.layer else {
            return bounds
        }
        let transform = (layer.presentation() ?? layer).transform
        guard CATransform3DIsAffine(transform) else {
            return bounds
        }
        let affine = CATransform3DGetAffineTransform(transform)
        let center = NSMakePoint(layer.bounds.width * (0.5 - layer.anchorPoint.x), layer.bounds.height * (0.5 - layer.anchorPoint.y))
        let displayedCenter = center.applying(affine)
        guard abs(affine.b) < 0.001, abs(affine.c) < 0.001, affine.a > 0, affine.d > 0, abs(displayedCenter.x - center.x) < 1, abs(displayedCenter.y - center.y) < 1 else {
            return bounds
        }
        return bounds.insetBy(dx: bounds.width * (1 - affine.a) / 2, dy: bounds.height * (1 - affine.d) / 2)
    }

    private static func cornerPath(_ rect: CGRect, bottomLeft: CGFloat, bottomRight: CGFloat, topRight: CGFloat, topLeft: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let minx = rect.minX, midx = rect.midX, maxx = rect.maxX
        let miny = rect.minY, midy = rect.midY, maxy = rect.maxY
        path.move(to: CGPoint(x: minx, y: midy))
        path.addArc(tangent1End: CGPoint(x: minx, y: miny), tangent2End: CGPoint(x: midx, y: miny), radius: bottomLeft)
        path.addArc(tangent1End: CGPoint(x: maxx, y: miny), tangent2End: CGPoint(x: maxx, y: midy), radius: bottomRight)
        path.addArc(tangent1End: CGPoint(x: maxx, y: maxy), tangent2End: CGPoint(x: midx, y: maxy), radius: topRight)
        path.addArc(tangent1End: CGPoint(x: minx, y: maxy), tangent2End: CGPoint(x: minx, y: midy), radius: topLeft)
        path.closeSubpath()
        return path
    }

    private static func keyframe(_ keyPath: String, _ values: [Any], _ keyTimes: [NSNumber], _ duration: Double) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.keyTimes = keyTimes
        animation.duration = duration
        animation.calculationMode = .linear
        animation.isRemovedOnCompletion = false
        animation.fillMode = .forwards
        return animation
    }

    private func finish() {
        guard !self.finished else {
            return
        }
        self.finished = true
        self.liveControl?.layer.removeAnimation(forKey: "modalMorph.liveControl")
        if self.opening {
            self.realView?.isHidden = false
        }
        if let content = self.liveContent {
            content.layer?.removeAnimation(forKey: "modalMorph.position")
            content.layer?.removeAnimation(forKey: "modalMorph.transform")
            content.layer?.removeAnimation(forKey: "modalMorph.opacity")
            content.layer?.transform = CATransform3DIdentity
            content.layer?.opacity = 1
            content.autoresizingMask = self.liveContentAutoresizing
            content.frame = self.liveContentFrame
            if let restore = self.restoreLiveContent {
                restore(content)
            } else {
                self.liveContentSuperview?.addSubview(content)
            }
            self.liveContent = nil
            self.restoreLiveContent = nil
            self.liveContentSuperview = nil
        }
        if self.autoFinishOnComplete {
            self.bubbleView.removeFromSuperview()
            self.extraView?.removeFromSuperview()
            self.extraView = nil
        }
    }

    public func cancel() {
        self.generation += 1
        self.bubbleView.layer?.removeAnimation(forKey: "modalMorph.position")
        self.finish()
    }
}
