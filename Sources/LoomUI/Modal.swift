import LoomPlatform

public protocol LoomMorphLiveLandingSource: AnyObject {
    var morphLandingLayer: CALayer? { get }
}

public protocol LoomMorphHoldObserving: AnyObject {
    func morphHoldDidChange(_ isHeld: Bool)
}

public protocol LoomMorphCornerProviding: AnyObject {
    var morphCornerRadius: CGFloat { get }
    var morphCorners: CACornerMask { get }
}

public protocol LoomFloatingAboveModals: AnyObject {}

public final class LoomModalView: LoomPlatformView {
    public struct Options: OptionSet {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let overlay = Options(rawValue: 1)
        public static let contentBelowBackground = Options(rawValue: 2)
        public static let redirectMouseAfterClosing = Options(rawValue: 4)
        fileprivate static let controllerSurface = Options(rawValue: 8)
    }

    public struct Style {
        public var dim: CGColor?
        public var background: CGColor?
        public var border: CGColor?
        public var cornerRadius: CGFloat
        public var inset: CGFloat
        public var fullScreen: Bool
        public var visualEffect: Bool
        public var closable: Bool
        public var shadow: Bool

        public init(dim: CGColor? = CGColor(gray: 0, alpha: 0.6), background: CGColor? = nil, border: CGColor? = nil, cornerRadius: CGFloat = 20, inset: CGFloat = 0, fullScreen: Bool = false, visualEffect: Bool = false, closable: Bool = true, shadow: Bool = true) {
            self.dim = dim
            self.background = background
            self.border = border
            self.cornerRadius = cornerRadius
            self.inset = inset
            self.fullScreen = fullScreen
            self.visualEffect = visualEffect
            self.closable = closable
            self.shadow = shadow
        }
    }

    public enum Appear: Equatable {
        case bottomToCenter
        case scaleCenter
        case scaleFrom(CGRect)
        case alpha
        case none
        case animateBackground
    }

    public enum Disappear: Equatable {
        case common
        case noneDelayed(CFTimeInterval)
        case noMorph
        case scaleToRect(CGRect, LoomPlatformView)
    }

    final class Container: LoomPlatformView {
        let clip: FlippedView
        let border: CALayer?
        let borderBackingView: LoomPlatformView?

        init(frame: CGRect, style: Style, scale: CGFloat, controllerSurface: Bool) {
            clip = FlippedView(frame: .zero)
            let backingView: LoomPlatformView?
            if controllerSurface, style.border != nil {
                let view = LoomPlatformView(frame: .zero)
                view.wantsLayer = true
                view.autoresizesSubviews = false
                view.backingLayer?.isOpaque = true
                view.backingLayer?.masksToBounds = true
                view.backingLayer?.backgroundColor = LoomColor.clear.cgColor
                backingView = view
            } else {
                backingView = nil
            }
            borderBackingView = backingView
            border = style.border.map { color in
                let layer = backingView?.backingLayer ?? CALayer()
                if backingView == nil { layer.anchorPoint = .zero }
                layer.borderWidth = 1 / scale
                layer.borderColor = color
                layer.cornerRadius = style.cornerRadius
                if #available(macOS 10.15, *) { layer.cornerCurve = .continuous }
                return layer
            }
            super.init(frame: frame)
            wantsLayer = true
            configureView(shadow: style.shadow)
            guard let layer = backingLayer else { return }
            layer.cornerRadius = style.cornerRadius
            if #available(macOS 10.15, *) { layer.cornerCurve = .continuous }
            layer.backgroundColor = style.background
            layer.masksToBounds = false
            layer.isOpaque = false
            layer.shouldRasterize = true
            layer.rasterizationScale = scale
            if let borderBackingView {
                borderBackingView.frame = bounds
                addSubview(borderBackingView)
            } else if let border {
                border.frame = bounds
                layer.addSublayer(border)
            }
            clip.wantsLayer = true
            clip.backingLayer?.masksToBounds = true
            clip.backingLayer?.cornerRadius = style.cornerRadius
            if #available(macOS 10.15, *) { clip.backingLayer?.cornerCurve = .continuous }
            clip.frame = contentFrame(for: frame.size)
            addSubview(clip)
        }

        required init?(coder: NSCoder) { nil }

        func contentFrame(for size: CGSize) -> CGRect {
            border == nil ? CGRect(origin: .zero, size: size) : CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)
        }
    }

    final class FlippedView: LoomPlatformView {
        weak var accessibilityHeader: LoomPlatformView?
    }

    struct Weak {
        weak var modal: LoomModalView?
    }

    static var presented: [Weak] = []

    public static var reduceMotion: () -> Bool = { false }
    public static var parentViewRedirect: ((LoomWindow) -> LoomPlatformView?)?
    public static var installWindowEscapeHandler: ((LoomWindow, @escaping () -> Void) -> (() -> Void)?)?
    public static var isExternalOverlayRoot: ((LoomPlatformView) -> Bool)?
    public static var floatsAboveModals: (LoomPlatformView) -> Bool = { $0 is LoomFloatingAboveModals }

    public let content: LoomPlatformView
    public let style: Style
    public let options: Options
    public private(set) var key: String?
    #if os(macOS)
    public internal(set) var overlayPresentation: LoomModalOverlayPresentation?
    #endif
    public var onBackgroundClick: (() -> Void)?
    public var onEscape: (() -> Bool)?
    public var onAppear: (() -> Void)?
    public var onDisappear: (() -> Void)?
    public var onParentResize: ((CGSize) -> Void)?

    let container: Container
    private let effect: EffectView?
    private var contentSize: CGSize
    var pressedOutside = false
    private var controllerPressWindowOrigin: CGPoint?
    var monitor: Any?
    var removeWindowEscapeHandler: (() -> Void)?
    var windowCloseObserver: NSObjectProtocol?
    #if os(iOS)
    weak var restoredResponder: UIResponder?
    #endif
    private var morphSource: (() -> LoomPlatformView?)?
    private var morph: LoomModalMorph?
    private weak var heldSource: LoomPlatformView?
    private var heldHidden = false
    private var heldOpacity: Float = 1
    private var heldViaOpacity = false
    private var sourceImage: CGImage?
    private weak var preparedSource: LoomPlatformView?
    private var preparedImage: CGImage?
    private var closeMorphRect: CGRect?
    private var closeMorphCorner: CGFloat = 0
    private var closeMorphCorners: CACornerMask = LoomModalMorph.allCorners
    private var presentedAnimated = false
    private var morphSnapshot: (image: CGImage, screenRect: CGRect)?
    private(set) public var isClosing = false

    public var isPresented: Bool { superview != nil && !isClosing }
    public var containerFrame: CGRect { container.frame }
    public var containerView: LoomPlatformView { container }
    public var clippedContainerView: LoomPlatformView { container.clip }

    public func mountControllerChrome(header: LoomPlatformView?, footer: LoomPlatformView) {
        if let header {
            container.clip.addSubview(header)
        }
        container.clip.addSubview(footer)
        container.clip.accessibilityHeader = header
    }

    var root: LoomPlatformView { effect ?? self }

    private var contentBelow: Bool { options.contains(.contentBelowBackground) }
    var isControllerSurface: Bool { options.contains(.controllerSurface) }

    private init(content: LoomPlatformView, size: CGSize, parent: LoomPlatformView, style: Style, options: Options) {
        self.content = content
        self.style = style
        self.options = options
        contentSize = CGSize(width: max(size.width, 2), height: max(size.height, 2))
        let scale = LoomModalView.scale(parent)
        var style = style
        if style.fullScreen || options.contains(.contentBelowBackground) { style.border = nil }
        let bounds = parent.bounds.insetBy(dx: style.inset, dy: style.inset)
        let containerSize = style.fullScreen ? bounds.size : LoomModalView.containerSize(contentSize, border: style.border != nil)
        container = Container(frame: CGRect(origin: .zero, size: containerSize), style: style, scale: scale, controllerSurface: options.contains(.controllerSurface))
        effect = style.visualEffect ? LoomModalView.makeEffect(frame: bounds) : nil
        super.init(frame: bounds)
        wantsLayer = true
        configureView()
        backingLayer?.backgroundColor = style.fullScreen ? style.background : style.dim
        backingLayer?.cornerRadius = style.inset
        autoresizingMask = [.width, .height]
        if let effect {
            frame = effect.bounds
            embed(in: effect)
        }
        if options.contains(.contentBelowBackground) {
            content.frame = CGRect(origin: .zero, size: contentSize)
            content.wantsLayer = true
        } else {
            if !isControllerSurface {
                content.frame = CGRect(origin: .zero, size: style.fullScreen ? container.clip.bounds.size : contentSize)
            }
            container.clip.addSubview(content)
        }
        addSubview(container)
        center()
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        removeEventHandlers()
        releaseSource()
    }

    static func containerSize(_ size: CGSize, border: Bool) -> CGSize {
        border ? CGSize(width: size.width + 2, height: size.height + 2) : size
    }

    private func centerContentBelow() {
        guard contentBelow, let parent = content.superview else { return }
        let size = content.frame.size
        content.setFrameOrigin(CGPoint(x: round((parent.bounds.width - size.width) / 2), y: round((parent.bounds.height - size.height) / 2)))
    }

    private func center() {
        centerContentBelow()
        if style.fullScreen {
            container.frame = bounds
            container.clip.frame = container.contentFrame(for: bounds.size)
            content.frame = container.clip.bounds
            return
        }
        container.setFrameOrigin(CGPoint(x: round((bounds.width - container.frame.width) / 2), y: round((bounds.height - container.frame.height) / 2)))
    }

    func didResize(from oldSize: CGSize) {
        center()
        if bounds.size != oldSize { onParentResize?(bounds.size) }
    }

    var dimColor: CGColor? {
        guard !style.fullScreen, effect == nil, superview != nil, let dim = style.dim, dim.alpha > 0, dim.alpha < 1 else { return nil }
        return dim
    }

    public static func makeControllerSurface(_ content: LoomPlatformView, size: CGSize, in parent: LoomPlatformView, style: Style) -> LoomModalView {
        LoomModalView(content: content, size: size, parent: parent, style: style, options: .controllerSurface)
    }

    public static func hasModals(in window: LoomWindow) -> Bool {
        presented.contains { $0.modal?.isClosing == false && $0.modal?.isPresented(in: window) == true }
    }

    public static func closeAll(in window: LoomWindow? = nil) {
        for modal in presented.compactMap(\.modal) where modal.style.closable && (window.map { modal.isPresented(in: $0) } ?? true) {
            modal.close()
        }
    }

    public static func isOverlayRoot(_ view: LoomPlatformView) -> Bool {
        presented.contains { $0.modal?.options.contains(.overlay) == true && $0.modal?.root === view }
    }

    private static func belowView(in parent: LoomPlatformView) -> LoomPlatformView? {
        parent.subviews.first { isOverlayRoot($0) || isExternalOverlayRoot?($0) == true }
            ?? parent.subviews.first(where: floatsAboveModals)
    }

    static func prepare(_ content: LoomPlatformView, size: CGSize, in parent: LoomPlatformView, style: Style, appear: Appear, animated: Bool, key: String?, morphFrom source: (() -> LoomPlatformView?)?, morphSnapshot: (image: CGImage, screenRect: CGRect)?, options: Options) -> LoomModalView {
        var source = source ?? (morphSnapshot == nil ? LoomModalMorphContext.current : nil)
        if source == nil, morphSnapshot == nil, let owner = LoomModalMorphContext.consumeOwner() {
            source = { [weak owner] in owner }
        }
        var snapshot = source == nil ? morphSnapshot : nil
        if source == nil, snapshot == nil, animated, appear == .bottomToCenter, !style.fullScreen, !options.contains(.contentBelowBackground), !LoomModalView.reduceMotion(), !LoomModalMorph.reduceMotion(), let pending = LoomModalMorphContext.consumeSnapshot() {
            snapshot = (pending.image, pending.screenRect)
        }
        let prepared = options.contains(.contentBelowBackground) ? nil : source.flatMap { LoomModalView.prepareMorphImage($0, parent: parent, animated: animated, style: style) }
        let modal = LoomModalView(content: content, size: size, parent: parent, style: style, options: options)
        modal.key = key
        modal.morphSource = source
        modal.preparedSource = prepared?.view
        modal.preparedImage = prepared?.image
        modal.morphSnapshot = snapshot
        return modal
    }

    func show(in parent: LoomPlatformView, appear: Appear, animated: Bool) {
        let window = parent.window
        let dimmedBelow = LoomModalView.lastDim(in: window, except: self)
        LoomModalView.presented.removeAll { $0.modal == nil }
        LoomModalView.presented.append(Weak(modal: self))
        let root = self.root
        presentedAnimated = animated
        root.backingLayer?.opacity = 0
        let below = options.contains(.overlay) ? nil : LoomModalView.belowView(in: parent)
        if contentBelow {
            content.backingLayer?.opacity = 0
            if options.contains(.overlay) {
                parent.addSubview(root)
                parent.addSubview(content)
            } else {
                if let below { parent.addSubview(content, positioned: .below, relativeTo: below) } else { parent.addSubview(content) }
                parent.addSubview(root, positioned: .above, relativeTo: content)
            }
            centerContentBelow()
        } else if let below {
            parent.addSubview(root, positioned: .below, relativeTo: below)
        } else {
            parent.addSubview(root)
        }
        CATransaction.flush()
        let source = morphCandidate()
        if let source {
            startOpenMorph(from: source)
        } else if let snapshot = morphSnapshot, animated, appear == .bottomToCenter, !style.fullScreen, !contentBelow, !LoomModalView.reduceMotion(), !LoomModalMorph.reduceMotion(), let window {
            startSnapshotMorph(snapshot, in: window)
        } else if animated, !LoomModalView.reduceMotion() {
            switch appear {
            case .alpha, .animateBackground: break
            default: LoomModalView.add(container.backingLayer, "opacity", from: 0.1, to: 1, duration: 0.25, spring: true)
            }
            if !style.fullScreen, let layer = container.backingLayer {
                let position = layer.position(of: container.frame)
                switch appear {
                case .bottomToCenter:
                    LoomModalView.add(layer, "position", from: NSValue(point: CGPoint(x: position.x, y: position.y + 100)), to: NSValue(point: position), duration: 0.2, spring: true)
                case .scaleCenter:
                    LoomModalView.scaleSpring(layer, from: 0.5, size: container.frame.size, scale: LoomModalView.scale(self), duration: 0.35)
                case let .scaleFrom(rect):
                    let to = container.frame
                    LoomModalView.add(layer, "opacity", from: 0.1, to: 1, duration: 0.15, spring: true)
                    LoomModalView.add(layer, "position", from: NSValue(point: layer.position(of: rect)), to: NSValue(point: layer.position(of: to)), duration: 0.3, spring: true)
                    LoomModalView.add(layer, "transform.scale.x", from: rect.width / max(1, to.width), to: 1, duration: 0.3, spring: true)
                    LoomModalView.add(layer, "transform.scale.y", from: rect.height / max(1, to.height), to: 1, duration: 0.3, spring: true)
                case .animateBackground:
                    if let effect = effect?.backingLayer { LoomModalView.add(effect, "opacity", from: 0, to: 1, duration: 0.2) }
                case .alpha, .none:
                    break
                }
            } else if style.fullScreen, appear == .animateBackground, let effect = effect?.backingLayer {
                LoomModalView.add(effect, "opacity", from: 0, to: 1, duration: 0.2)
            }
        }
        if dimColor != nil {
            dimmedBelow?.setDim(visible: false, against: self, duration: animated ? 0.15 : 0)
        }
        if animated, let layer = backingLayer {
            LoomModalView.add(layer, "opacity", from: 0, to: 1, duration: 0.15, completion: { [weak self] _ in self?.onAppear?() })
        } else {
            onAppear?()
        }
        if contentBelow {
            if animated, !LoomModalView.reduceMotion() {
                LoomModalView.add(content.backingLayer, "opacity", from: 0.1, to: 1, duration: 0.4, spring: true)
            }
            content.backingLayer?.opacity = 1
        }
        root.backingLayer?.opacity = 1
        if morph != nil, let source { holdSource(source) }
        installEventHandlers()
    }

    private static func prepareMorphImage(_ source: () -> LoomPlatformView?, parent: LoomPlatformView, animated: Bool, style: Style) -> (view: LoomPlatformView, image: CGImage)? {
        guard animated, !LoomModalView.reduceMotion(), !LoomModalMorph.reduceMotion(), !style.fullScreen, let window = parent.window else { return nil }
        guard let view = source(), view.window === window, !view.isHiddenOrHasHiddenAncestor, view.bounds.width >= 1, view.bounds.height >= 1 else { return nil }
        CATransaction.flush()
        guard let image = LoomModalMorph.controlImage(view) else { return nil }
        return (view, image)
    }

    private func morphCandidate() -> LoomPlatformView? {
        guard presentedAnimated, let morphSource, !contentBelow, !LoomModalView.reduceMotion(), !LoomModalMorph.reduceMotion(), !style.fullScreen else { return nil }
        guard let source = morphSource(), source.window === window, source === heldSource || !source.isHiddenOrHasHiddenAncestor, source.bounds.width >= 1, source.bounds.height >= 1 else { return nil }
        return source
    }

    private var morphBorder: (CGFloat, CGColor?) {
        guard let border = container.border else { return (0, nil) }
        return (border.borderWidth, border.borderColor)
    }

    private func startOpenMorph(from source: LoomPlatformView) {
        let sourceRect = convert(source.bounds, from: source)
        let displayed = convert(LoomModalMorph.displayedBounds(source), from: source)
        sourceImage = source === preparedSource ? preparedImage : LoomModalMorph.controlImage(source)
        preparedSource = nil
        preparedImage = nil
        let shape = LoomModalView.controlShape(source)
        if !(source is LoomMorphLiveLandingSource) { closeMorphRect = sourceRect }
        closeMorphCorner = shape.radius
        closeMorphCorners = shape.corners
        let border = morphBorder
        let clip = container.clip
        morph = LoomModalMorph.open(host: self, realView: container, liveContent: clip, restoreLiveContent: { [weak self] view in self?.reattach(view) }, controlImage: sourceImage, modalImage: nil, backgroundColor: style.background, borderWidth: border.0, borderColor: border.1, cornerRadius: style.cornerRadius, controlCornerRadius: shape.radius, controlCorners: shape.corners, from: displayed, to: container.frame, completion: { [weak self] in
            self?.morph = nil
        })
    }

    private func startSnapshotMorph(_ snapshot: (image: CGImage, screenRect: CGRect), in window: LoomWindow) {
        morphSnapshot = nil
        let rect = convert(window.convertFromScreen(snapshot.screenRect), from: nil)
        let border = morphBorder
        morph = LoomModalMorph.open(host: self, realView: container, liveContent: container.clip, restoreLiveContent: { [weak self] view in self?.reattach(view) }, controlImage: snapshot.image, modalImage: nil, backgroundColor: style.background, borderWidth: border.0, borderColor: border.1, cornerRadius: style.cornerRadius, controlCornerRadius: 0, from: rect, to: container.frame, completion: { [weak self] in
            self?.morph = nil
        })
    }

    private func reattach(_ view: LoomPlatformView) {
        view.frame = container.contentFrame(for: container.bounds.size)
        container.addSubview(view)
    }

    static func controlShape(_ view: LoomPlatformView) -> (radius: CGFloat, corners: CACornerMask) {
        let circle = min(view.bounds.width, view.bounds.height) / 2
        guard circle > 0 else { return (0, LoomModalMorph.allCorners) }
        let threshold = min(view.bounds.width, view.bounds.height) * 0.7
        func scan(_ layer: CALayer) -> CGFloat {
            var radius = layer.cornerRadius
            for sub in layer.sublayers ?? [] where min(sub.bounds.width, sub.bounds.height) >= threshold {
                radius = max(radius, scan(sub))
            }
            return radius
        }
        func scan(_ v: LoomPlatformView) -> (CGFloat, CACornerMask) {
            if let provider = v as? LoomMorphCornerProviding { return (provider.morphCornerRadius, provider.morphCorners) }
            var best = (v.backingLayer.map(scan) ?? 0, LoomModalMorph.allCorners)
            for sub in v.subviews where min(sub.bounds.width, sub.bounds.height) >= threshold {
                let hit = scan(sub)
                if hit.0 > best.0 { best = hit }
            }
            return best
        }
        let hit = scan(view)
        return (min(circle, hit.0), hit.1)
    }

    private func holdSource(_ view: LoomPlatformView) {
        heldSource = view
        if LoomModalView.hostsVisualEffect(view) {
            heldViaOpacity = false
            heldHidden = view.isHidden
            view.isHidden = true
        } else {
            heldViaOpacity = true
            heldOpacity = view.backingLayer?.opacity ?? 1
            view.backingLayer?.opacity = 0
        }
        (view as? LoomMorphHoldObserving)?.morphHoldDidChange(true)
    }

    private static func hostsVisualEffect(_ view: LoomPlatformView) -> Bool {
        view is EffectView || view.subviews.contains(where: hostsVisualEffect)
    }

    private func releaseSource() {
        guard let view = heldSource else { return }
        heldSource = nil
        if heldViaOpacity {
            view.backingLayer?.opacity = heldOpacity
        } else {
            view.isHidden = heldHidden
        }
        heldViaOpacity = false
        (view as? LoomMorphHoldObserving)?.morphHoldDidChange(false)
    }

    func handleEscape() {
        guard onEscape?() != true, style.closable else { return }
        close()
    }

    var isTop: Bool {
        LoomModalView.presented.last(where: { $0.modal?.window === window && $0.modal?.isClosing == false })?.modal === self
    }

    private static func lastDim(in window: LoomWindow?, except: LoomModalView?) -> LoomModalView? {
        presented.compactMap(\.modal).last { $0 !== except && $0.window === window && !$0.isClosing && $0.dimColor != nil }
    }

    func setDim(visible: Bool, against other: LoomModalView, duration: CFTimeInterval) {
        guard let color = dimColor, let layer = backingLayer else { return }
        layer.backgroundColor = visible ? color : CGColor(gray: 0, alpha: 0)
        guard duration > 0, let otherAlpha = other.dimColor?.alpha else { return }
        let steps = (0...10).map { CGFloat($0) / 10 }
        let animation = CAKeyframeAnimation(keyPath: "backgroundColor")
        animation.values = steps.map { value -> CGColor in
            let otherOpacity = visible ? 1 - value : value
            let alpha = max(0, 1 - (1 - color.alpha) / (1 - otherAlpha * otherOpacity))
            return color.copy(alpha: alpha) ?? color
        }
        animation.keyTimes = steps.map { NSNumber(value: Double($0)) }
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(animation, forKey: "backgroundColor")
    }

    public func resize(_ size: CGSize, animated: Bool = true) {
        resize(size, animated: animated, updatesContent: true)
    }

    public func resizeControllerSurface(_ size: CGSize, animated: Bool) {
        resize(size, animated: animated, updatesContent: false)
    }

    private func resize(_ size: CGSize, animated: Bool, updatesContent: Bool) {
        guard !style.fullScreen else { return }
        if contentBelow {
            contentSize = CGSize(width: max(size.width, 2), height: max(size.height, 2))
            content.setFrameSize(contentSize)
            centerContentBelow()
            return
        }
        let morphing = morph?.isOpening == true
        let animated = animated && !morphing
        let size = CGSize(width: max(size.width, 2), height: max(size.height, 2))
        contentSize = size
        let full = LoomModalView.containerSize(size, border: container.border != nil)
        let target = CGRect(x: round((bounds.width - full.width) / 2), y: round((bounds.height - full.height) / 2), width: full.width, height: full.height)
        guard target != container.frame else { return }
        let duration: CFTimeInterval? = animated ? 0.2 : nil
        LoomModalView.change(container, to: target, duration: duration)
        LoomModalView.change(container.clip, to: container.contentFrame(for: full), duration: duration)
        if let backingView = container.borderBackingView {
            LoomModalView.change(backingView, to: CGRect(origin: .zero, size: full), duration: duration)
        } else if let border = container.border {
            LoomModalView.change(border, size: full, duration: duration)
        }
        if updatesContent {
            LoomModalView.change(content, to: CGRect(origin: .zero, size: size), duration: duration)
        }
        if morphing {
            morph?.retarget(to: target, contentSize: container.contentFrame(for: full).size)
        }
    }

    public func close(_ disappear: Disappear = .common, completion: (() -> Void)? = nil) {
        guard !isClosing else { return }
        let window = self.window
        let wasDimOwner = LoomModalView.lastDim(in: window, except: nil) === self
        isClosing = true
        removeEventHandlers()
        LoomModalView.presented.removeAll { $0.modal == nil || $0.modal === self }
        if wasDimOwner, let below = LoomModalView.lastDim(in: window, except: self) {
            if case .noneDelayed = disappear {
                below.setDim(visible: true, against: self, duration: 0)
            } else {
                below.setDim(visible: true, against: self, duration: 0.25)
            }
        }
        let root = self.root
        let below = contentBelow ? content : nil
        let finish: () -> Void = { [weak self, weak root, weak below] in
            root?.removeFromSuperview()
            below?.removeFromSuperview()
            self?.releaseSource()
            self?.didFinishClosing()
            self?.onDisappear?()
            completion?()
        }
        if disappear == .common, closeMorph(finish: finish) {
            return
        }
        if heldSource is LoomMorphLiveLandingSource {
            morph?.cancel()
            morph = nil
        }
        releaseSource()
        switch disappear {
        case let .noneDelayed(duration):
            if duration > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: finish)
            } else {
                finish()
            }
            return
        case .common, .noMorph, .scaleToRect:
            guard let layer = root.backingLayer else { return finish() }
            if let below {
                LoomModalView.add(below.backingLayer, "opacity", from: 1, to: 0, duration: 0.25, removeOnCompletion: false)
            }
            LoomModalView.add(layer, "opacity", from: 1, to: 0, duration: 0.25, removeOnCompletion: false, completion: { _ in finish() })
        }
        if case let .scaleToRect(rect, view) = disappear {
            let old = view.convert(view.bounds, to: root)
            root.addSubview(view)
            guard let layer = view.backingLayer else { return }
            LoomModalView.add(layer, "position", from: NSValue(point: layer.position(of: old)), to: NSValue(point: layer.position(of: rect)), duration: 0.25, spring: true, removeOnCompletion: false)
            LoomModalView.add(layer, "transform.scale.x", from: 1, to: rect.width / max(1, old.width), duration: 0.25, spring: true, removeOnCompletion: false)
            LoomModalView.add(layer, "transform.scale.y", from: 1, to: rect.height / max(1, old.height), duration: 0.25, spring: true, removeOnCompletion: false)
        }
    }

    private func closeMorph(finish: @escaping () -> Void) -> Bool {
        var target: CGRect?
        var corner: CGFloat = 0
        var corners = LoomModalMorph.allCorners
        var live: (layer: CALayer, host: LoomPlatformView)?
        if morphSource != nil {
            if let source = morphCandidate() {
                if let landing = source as? LoomMorphLiveLandingSource, source === heldSource, container.clip.frame.width >= 1, container.clip.frame.height >= 1, let layer = landing.morphLandingLayer, let host = source.superview {
                    live = (layer, host)
                }
                if !(source is LoomMorphLiveLandingSource) || live != nil {
                    target = convert(source.bounds, from: source)
                    let shape = LoomModalView.controlShape(source)
                    corner = shape.radius
                    corners = shape.corners
                }
            } else if let stored = closeMorphRect, sourceImage != nil {
                target = stored
                corner = closeMorphCorner
                corners = closeMorphCorners
            }
        }
        guard let target, let layer = backingLayer else { return false }
        if live == nil {
            let from = layer.backgroundColor
            layer.backgroundColor = CGColor(gray: 0, alpha: 0)
            let dim = CABasicAnimation(keyPath: "backgroundColor")
            dim.fromValue = from
            dim.toValue = CGColor(gray: 0, alpha: 0)
            dim.duration = 0.4
            dim.timingFunction = CAMediaTimingFunction(name: .easeOut)
            dim.isRemovedOnCompletion = false
            dim.fillMode = .forwards
            layer.add(dim, forKey: "modalMorph.dim")
        }
        let border = morphBorder
        let image = live == nil ? sourceImage : nil
        let starting = live != nil ? morph?.presentedOpeningFrame : nil
        morph?.cancel()
        let root = self.root
        morph = LoomModalMorph.close(host: self, realView: container, liveContent: container.clip, restoreLiveContent: { [weak self] view in self?.reattach(view) }, controlImage: image, modalImage: nil, backgroundColor: style.background, borderWidth: border.0, borderColor: border.1, cornerRadius: style.cornerRadius, controlCornerRadius: corner, controlCorners: corners, to: target, from: container.frame, liveControl: live, startingFrame: starting, completion: { [weak self, weak root] in
            if live != nil {
                self?.morph?.cancel()
                self?.morph = nil
                finish()
                return
            }
            self?.morph = nil
            self?.releaseSource()
            guard let rootLayer = root?.backingLayer else { return finish() }
            LoomModalView.add(rootLayer, "opacity", from: 1, to: 0, duration: 0.15, removeOnCompletion: false, completion: { _ in finish() })
        })
        return true
    }

    func redirectedHit(_ hit: LoomPlatformView?) -> LoomPlatformView? {
        guard options.contains(.redirectMouseAfterClosing) else { return hit }
        return hit === self || hit === container || hit === container.clip ? nil : hit
    }

    private func outside(_ location: CGPoint, requiresBackground: Bool = true) -> Bool {
        let point = convert(location, from: nil)
        return (!requiresBackground || bounds.contains(point)) && !container.frame.contains(point)
    }

    func beginPress(at location: CGPoint, control: Bool) {
        if isControllerSurface {
            controllerPressWindowOrigin = window?.frame.origin
            if control {
                pressedOutside = false
                return
            }
        }
        pressedOutside = !isClosing && outside(location)
    }

    func endPress(at location: CGPoint, control: Bool) {
        defer {
            pressedOutside = false
            controllerPressWindowOrigin = nil
        }
        if isControllerSurface {
            guard !control else { return }
            if let controllerPressWindowOrigin, let window, controllerPressWindowOrigin != window.frame.origin { return }
        }
        guard pressedOutside, outside(location, requiresBackground: !isControllerSurface) else { return }
        if let onBackgroundClick {
            onBackgroundClick()
        } else if style.closable {
            close()
        }
    }

    static func prepare(_ views: [LoomPlatformView], attach: () -> Void) -> () -> Void {
        let layers = views.compactMap(\.backingLayer).filter { $0.superlayer == nil }
        let opacities = layers.map(\.opacity)
        layers.forEach { $0.opacity = 0 }
        attach()
        if !layers.isEmpty { CATransaction.flush() }
        return {
            for (layer, opacity) in zip(layers, opacities) { layer.opacity = opacity }
        }
    }

    static func add(_ layer: CALayer?, _ keyPath: String, from: Any, to: Any, duration: CFTimeInterval, spring: Bool = false, removeOnCompletion: Bool = true, completion: ((Bool) -> Void)? = nil) {
        guard let layer else { return }
        let animation: CABasicAnimation
        if spring {
            let s = CASpringAnimation(keyPath: keyPath)
            s.mass = 3
            s.stiffness = 1000
            s.damping = 500
            s.initialVelocity = 0
            s.duration = 0.5
            s.timingFunction = CAMediaTimingFunction(name: .linear)
            s.speed = Float(s.duration / duration)
            animation = s
        } else {
            animation = CABasicAnimation(keyPath: keyPath)
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        }
        animation.fromValue = from
        animation.toValue = to
        animation.isRemovedOnCompletion = removeOnCompletion
        animation.fillMode = .forwards
        if let completion { animation.delegate = LoomRevealDelegate(completion) }
        layer.add(animation, forKey: keyPath)
    }

    static func scaleSpring(_ layer: CALayer, from: CGFloat, size: CGSize, scale: CGFloat, duration: CFTimeInterval) {
        let a = CASpringAnimation(keyPath: "transform")
        a.mass = 5
        a.stiffness = 900
        a.damping = 88
        a.initialVelocity = 0
        a.duration = a.settlingDuration
        a.timingFunction = CAMediaTimingFunction(name: .linear)
        let cx = floor(size.width / 2 * scale) / scale - layer.anchorPoint.x * size.width, cy = floor(size.height / 2 * scale) / scale - layer.anchorPoint.y * size.height
        func transform(_ s: CGFloat) -> CATransform3D {
            CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(cx, cy, 0), s, s, 1), -cx, -cy, 0)
        }
        a.fromValue = NSValue(caTransform3D: transform(from))
        a.toValue = NSValue(caTransform3D: transform(1))
        a.isRemovedOnCompletion = true
        a.fillMode = .forwards
        a.speed = Float(a.duration / duration)
        layer.add(a, forKey: "transform")
    }

    static func change(_ view: LoomPlatformView, to frame: CGRect, duration: CFTimeInterval?) {
        if let duration, let layer = view.backingLayer {
            if layer.position(of: frame) != layer.position(of: view.frame) {
                var from = view.frame
                if layer.animation(forKey: "position") != nil, let p = layer.presentation() { from = p.frame }
                add(layer, "position", from: NSValue(point: layer.position(of: from)), to: NSValue(point: layer.position(of: frame)), duration: duration)
            }
            if frame.size != view.frame.size {
                animateSize(layer, to: frame.size, duration: duration)
            }
        } else {
            view.backingLayer?.removeAnimation(forKey: "position")
            view.backingLayer?.removeAnimation(forKey: "bounds")
            view.backingLayer?.removeAnimation(forKey: "bounds.size.height")
        }
        view.frame = frame
    }

    static func change(_ layer: CALayer, size: CGSize, duration: CFTimeInterval?) {
        if let duration, layer.bounds.size != size {
            animateSize(layer, to: size, duration: duration)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.bounds = CGRect(origin: .zero, size: size)
        CATransaction.commit()
    }

    private static func animateSize(_ layer: CALayer, to size: CGSize, duration: CFTimeInterval) {
        var present = layer.bounds
        if layer.animation(forKey: "bounds") != nil || layer.animation(forKey: "bounds.size.height") != nil, let p = layer.presentation() {
            present.size = p.bounds.size
        }
        if present.width == size.width {
            layer.removeAnimation(forKey: "bounds")
            add(layer, "bounds.size.height", from: present.height, to: size.height, duration: duration)
        } else {
            layer.removeAnimation(forKey: "bounds.size.height")
            add(layer, "bounds", from: NSValue(rect: present), to: NSValue(rect: CGRect(origin: present.origin, size: size)), duration: duration)
        }
    }
}
