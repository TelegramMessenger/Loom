import AppKit
import LoomCore
import LoomCoreAnimation

public final class LoomNavigationController<Screen: AnyObject> {
    public let stage: LoomNavigationStage
    public private(set) var screens: [Screen]
    public private(set) var displayed: Screen
    public var previous: Screen? { screens.dropLast().last }
    public var locked = false
    private var generation = 0
    private let swipe = LoomSwipeBack()
    private var interaction: (active: LoomPage, previous: LoomPage)?
    public var onDisplay: ((Screen) -> Void)?

    private final class Focus {
        weak var view: NSView?

        init(_ view: NSView) {
            self.view = view
        }
    }

    private var focus: [ObjectIdentifier: Focus] = [:]

    public init(root: Screen) {
        screens = [root]
        displayed = root
        stage = LoomNavigationStage(frame: .zero)
    }

    public func setRoot(_ screen: Screen) {
        if let root = screens.first, root !== screen { remove(root) }
        insert(screen, at: 0)
    }

    public func insert(_ screen: Screen, at index: Int) {
        if let old = screens.firstIndex(where: { $0 === screen }) { screens.remove(at: old) }
        screens.insert(screen, at: max(0, min(index, screens.count)))
    }

    @discardableResult
    public func remove(_ screen: Screen) -> Bool {
        guard let index = screens.firstIndex(where: { $0 === screen }) else { return false }
        screens.remove(at: index)
        forgetFocus(for: screen)
        return true
    }

    @discardableResult
    public func truncate(to count: Int) -> [Screen] {
        guard (0..<screens.count).contains(count) else { return [] }
        let removed = Array(screens.dropFirst(count))
        screens.removeLast(removed.count)
        for screen in removed { forgetFocus(for: screen) }
        return removed
    }

    public func push(_ screen: Screen) {
        insert(screen, at: screens.count)
    }

    @discardableResult
    public func pop() -> Screen? {
        guard screens.count > 1 else { return nil }
        let screen = screens.removeLast()
        forgetFocus(for: screen)
        return screen
    }

    @discardableResult
    public func replace(with screen: Screen, above root: Screen) -> [Screen] {
        let removed = screens.filter { $0 !== root && $0 !== screen }
        screens = screen === root ? [root] : [root, screen]
        for screen in removed {
            forgetFocus(for: screen)
        }
        return removed
    }

    @discardableResult
    public func popToRoot() -> [Screen] { truncate(to: 1) }

    public func beginSwipe(active: LoomPage, previous: LoomPage, distanceThreshold: Bool) {
        locked = true
        stage.swipeBackUsesDistanceThreshold = distanceThreshold
        interaction = (active, previous)
        swipe.begin(on: stage, active: active, previous: previous)
    }

    public func trackSwipe(_ delta: CGFloat, geometry: LoomStageGeometry) -> CGFloat {
        guard let pair = interaction else { return 0 }
        return swipe.update(on: stage, delta: delta, geometry: geometry, active: pair.active.view, activeMetrics: pair.active.metrics,
                            previous: pair.previous.view, previousMetrics: pair.previous.metrics)
    }

    public func cancelSwipe(geometry: LoomStageGeometry, duration: CFTimeInterval, curve: CAMediaTimingFunctionName?, animated: Bool) {
        guard let pair = interaction else { return }
        interaction = nil
        locked = false
        let hidden = previous
        swipe.cancel(on: stage, geometry: geometry, active: pair.active.view, activeMetrics: pair.active.metrics,
                     previous: pair.previous.view, previousMetrics: pair.previous.metrics, duration: duration, curve: curve,
                     animated: animated, previousStillHidden: { [weak self, weak hidden] in self?.displayed !== hidden })
    }

    public var interactiveX: CGFloat? { interaction.map { stage.logicalX(of: $0.previous.view) } }

    public func display(_ screen: Screen, page: LoomPage, replacing outgoing: LoomPage?, push: Bool,
                        geometry: LoomStageGeometry, duration: CFTimeInterval, interactiveX: CGFloat?,
                        updateHeaders: () -> Void, departed: @escaping () -> Void, arrived: @escaping () -> Void,
                        cleanup: @escaping () -> Void) {
        generation &+= 1
        let ticket = generation
        let previous = displayed
        locked = true
        let commit = {
            self.displayed = screen
            self.onDisplay?(screen)
        }
        let finish = { [weak self] in
            defer { cleanup() }
            guard let self, self.generation == ticket, self.displayed === screen else { return }
            arrived()
            if self.generation == ticket { self.locked = false }
        }
        defer {
            if interaction != nil {
                interaction = nil
                swipe.removeUnderlays()
            }
        }
        guard let outgoing else {
            stage.addSubview(page.view)
            commit()
            departed()
            finish()
            updateHeaders()
            return
        }
        let plan = LoomTransitionPlan(isPush: push, geometry: geometry, incoming: page.metrics, outgoing: outgoing.metrics,
                                      outgoingX: stage.logicalX(of: outgoing.view), interactiveX: interactiveX)
        stage.transition(isPush: push, incoming: page, outgoing: outgoing, plan: plan, motion: geometry.motion(base: duration),
                         interactive: interactiveX != nil, commit: commit, updateHeaders: updateHeaders,
                         outgoingFinished: { [weak self] _ in
                             guard let self, self.displayed !== previous else { return }
                             departed()
                         }, incomingFinished: { _ in finish() })
    }

    public func rememberFocus(for screen: Screen, in page: NSView, window: NSWindow) {
        var view = window.firstResponder as? NSView
        if let editor = view as? NSTextView, editor.isFieldEditor {
            view = editor.delegate as? NSView
        }
        guard let view, view.isDescendant(of: page), view !== page else { return }
        focus[ObjectIdentifier(screen)] = Focus(view)
    }

    public func forgetFocus(for screen: Screen) {
        focus.removeValue(forKey: ObjectIdentifier(screen))
    }

    @discardableResult
    public func restoreFocus(for screen: Screen, in page: NSView, window: NSWindow) -> Bool {
        guard let view = focus.removeValue(forKey: ObjectIdentifier(screen))?.view,
              view.window === window, !view.isHiddenOrHasHiddenAncestor, view.isDescendant(of: page) else { return false }
        return window.makeFirstResponder(view)
    }
}

extension LoomNavigationController {
    public func push(contentsOf pages: [Screen], display: (Screen) -> Void = { _ in }) {
        guard let last = pages.last else { return }
        for page in pages { push(page) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        display(last)
        CATransaction.commit()
    }
}

public struct LoomSectionMotion: Equatable {
    public var duration: CFTimeInterval
    public var timing: CAMediaTimingFunction
    public var shift: CGFloat?

    public init(duration: CFTimeInterval, timing: CAMediaTimingFunction, shift: CGFloat? = nil) {
        self.duration = max(0, duration)
        self.timing = timing
        self.shift = shift.map { max(0, $0) }
    }
}

public protocol LoomStageDropTarget: AnyObject {
    func enter(_ sender: NSDraggingInfo)
    func updateDrop(at location: NSPoint)
    func performDrop(at location: NSPoint) -> Bool
    func endDrop()
}

public final class LoomNavigationStage: NSView {
    public weak var dropTarget: LoomStageDropTarget?

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { dropTarget != nil || super.acceptsFirstMouse(for: event) }
    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let dropTarget else { return [] }
        dropTarget.enter(sender)
        return .copy
    }
    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let dropTarget else { return [] }
        dropTarget.updateDrop(at: sender.draggingLocation)
        return .copy
    }
    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { dropTarget?.performDrop(at: sender.draggingLocation) ?? false }
    public override func draggingExited(_ sender: NSDraggingInfo?) { dropTarget?.endDrop() }
    public override func draggingEnded(_ sender: NSDraggingInfo?) { dropTarget?.endDrop() }

    private static let positionKey = "position"
    private static let opacityKey = "opacity"
    public static var standardHeaderMotion: LoomSectionMotion { LoomSectionMotion(duration: NavigationLayout.metrics.dimension("header"), timing: CAMediaTimingFunction(name: .init(rawValue: NavigationLayout.metrics.layoutName("headerCurve")))) }
    public static var headerMotion = standardHeaderMotion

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

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        autoresizesSubviews = false
    }

    required init?(coder: NSCoder) { nil }

    public override var isFlipped: Bool { true }
    public override var wantsDefaultClipping: Bool { false }

    public func prepareTransition(to incoming: NSView, from outgoing: NSView, isPush: Bool, updateHeaders: () -> Void) -> () -> Void {
        let layer = incoming.layer
        let detached = layer?.superlayer == nil
        let opacity = layer?.opacity ?? 1
        if detached { layer?.opacity = 0 }
        addSubview(incoming, positioned: isPush ? .above : .below, relativeTo: outgoing.superview === self ? outgoing : nil)
        updateHeaders()
        if detached { CATransaction.flush() }
        return {
            if detached { layer?.opacity = opacity }
        }
    }

    public struct Header {
        public let view: NSView
        public let height: CGFloat
        public let realHeight: CGFloat

        public init(view: NSView, height: CGFloat, realHeight: CGFloat) {
            self.view = view
            self.height = height
            self.realHeight = realHeight
        }
    }

    @discardableResult
    public func layoutHeaders(_ headers: [Header], x: CGFloat, width: CGFloat, place: (NSView, NSRect) -> Void) -> CGFloat {
        var reserved: CGFloat = 0
        var bottom: CGFloat = 0
        for header in headers {
            let top = max(reserved, bottom)
            let dismissal = header.view.layer?.animation(forKey: Self.positionKey)?.delegate as? AnimationCompletion
            dismissal?.completion = nil
            if header.view.superview !== self {
                addSubview(header.view)
            }
            place(header.view, NSRect(x: x, y: top, width: width, height: header.realHeight))
            if let dismissal, header.view.layer?.animation(forKey: Self.positionKey)?.delegate === dismissal {
                header.view.layer?.removeAnimation(forKey: Self.positionKey)
            }
            bottom = top + header.realHeight
            reserved += header.height
        }
        return max(0, bottom - reserved)
    }

    public static func dismissHeader(_ view: NSView, height: CGFloat, animated: Bool) {
        let motion = headerMotion
        guard animated, motion.duration > 0, let layer = view.layer else {
            view.removeFromSuperview()
            return
        }
        let from = layer.position
        let to = NSPoint(x: from.x, y: from.y - height - view.frame.minY)
        guard from != to else {
            view.removeFromSuperview()
            return
        }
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

    public func raiseHeaders(_ headers: [Header]) {
        for header in headers {
            addSubview(header.view, positioned: .above, relativeTo: nil)
        }
    }

    public func setPageFrame(_ frame: NSRect, for page: NSView, animated: Bool) {
        guard page.frame != frame else { return }
        guard animated, let layer = page.layer else {
            page.layer?.removeAnimation(forKey: "loom.header.position")
            page.layer?.removeAnimation(forKey: "loom.header.bounds")
            page.frame = frame
            return
        }
        let presentation = layer.presentation() ?? layer
        let y = presentation.position.y
        let bounds = presentation.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        page.frame = frame
        if y != layer.position.y {
            Self.animate(layer, key: "loom.header.position", keyPath: "position.y", from: y, to: layer.position.y, duration: Self.headerMotion.duration, curve: nil, timing: Self.headerMotion.timing)
        }
        if bounds.size != layer.bounds.size {
            Self.animate(layer, key: "loom.header.bounds", keyPath: "bounds", from: NSValue(rect: bounds), to: NSValue(rect: layer.bounds), duration: Self.headerMotion.duration, curve: nil, timing: Self.headerMotion.timing)
        }
        CATransaction.commit()
    }

    public static let directionDidChange = Notification.Name("LoomNavigationStageDirectionDidChange")

    public static var rightToLeft = false {
        didSet {
            guard rightToLeft != oldValue else { return }
            NotificationCenter.default.post(name: directionDidChange, object: nil)
        }
    }

    public static func pageX(_ x: CGFloat, width: CGFloat, in containerWidth: CGFloat) -> CGFloat {
        NavigationLayout.evaluate("axis", [.double(x), .double(width), .double(containerWidth), .bool(rightToLeft)]).dimension("x")
    }

    public static var sectionMotion: LoomSectionMotion?

    public static func retreat(width: CGFloat, fullSlide: Bool) -> CGFloat {
        NavigationLayout.evaluate("retreat", [.double(width), .bool(fullSlide), sectionMotion?.shift.map { .double($0) } ?? .null]).dimension("x")
    }

    public static func swipePosition(delta: CGFloat, width: CGFloat, activeX: CGFloat, previousX: CGFloat, fullSlide: Bool) -> (position: CGFloat, previous: CGFloat, opacity: Float) {
        let frame = NavigationLayout.evaluate("swipe", [.double(delta), .double(width), .double(activeX), .double(previousX), .bool(fullSlide)])
        return (frame.dimension("position"), frame.dimension("previous"), Float(frame.dimension("opacity")))
    }

    public static func move(_ view: NSView, to x: CGFloat, duration: CFTimeInterval, animated: Bool = true, curve: CAMediaTimingFunctionName? = nil, timing: CAMediaTimingFunction? = nil, completion: ((Bool) -> Void)? = nil) {
        guard x.isFinite else {
            completion?(false)
            return
        }
        let origin = view.frame.origin
        let target = NSPoint(x: x, y: origin.y)
        guard let layer = view.layer else {
            view.setFrameOrigin(target)
            completion?(true)
            return
        }
        let moving = layer.animation(forKey: positionKey) != nil
        let from = moving ? layer.presentation()?.frame.minX ?? origin.x : origin.x
        guard let plan = LoomBasicAnimation(from: Double(from), to: Double(x), duration: duration, animated: animated) else {
            if moving && (!animated || !duration.isFinite || duration <= 0 || target != origin) {
                layer.removeAnimation(forKey: positionKey)
            }
            view.setFrameOrigin(target)
            completion?(true)
            return
        }
        let offset = NSPoint(x: CGFloat(plan.from - plan.to), y: 0)
        view.setFrameOrigin(target)
        animate(layer, key: positionKey, from: NSValue(point: offset), to: NSValue(point: .zero), duration: plan.duration, curve: curve, timing: timing, additive: true, completion: completion)
    }

    public static func fade(_ view: NSView, to value: Float, duration: CFTimeInterval, animated: Bool = true, curve: CAMediaTimingFunctionName? = nil, timing: CAMediaTimingFunction? = nil) {
        guard value.isFinite, let layer = view.layer else { return }
        let target = min(1, max(0, value))
        let moving = layer.animation(forKey: opacityKey) != nil
        let from = moving ? layer.presentation()?.opacity ?? layer.opacity : layer.opacity
        if let plan = LoomBasicAnimation(from: Double(from), to: Double(target), duration: duration, animated: animated) {
            animate(layer, key: opacityKey, from: Float(plan.from), to: Float(plan.to), duration: plan.duration, curve: curve, timing: timing)
        } else if moving && (!animated || !duration.isFinite || duration <= 0 || target != layer.opacity) {
            layer.removeAnimation(forKey: opacityKey)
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
            let spring = CASpringAnimation(keyPath: keyPath ?? key)
            spring.mass = 3
            let style = NavigationLayout.metrics
            spring.stiffness = style.dimension("stiffness")
            spring.damping = style.dimension("damping")
            spring.initialVelocity = 0
            spring.duration = style.dimension("duration")
            spring.speed = Float(spring.duration / duration)
            spring.timingFunction = CAMediaTimingFunction(name: .init(rawValue: NavigationLayout.metrics.layoutName("springCurve")))
            animation = spring
        }
        animation.fromValue = from
        animation.toValue = to
        animation.fillMode = .forwards
        animation.delegate = completion.map(AnimationCompletion.init)
        animation.isAdditive = additive
        layer.add(animation, forKey: key)
    }
}

extension LoomSwipeTracker {
    public init?(_ event: NSEvent, inverted: Bool) {
        guard event.type == .scrollWheel, event.phase == .began, Self.begins(scrollingDeltaX: event.scrollingDeltaX, scrollingDeltaY: event.scrollingDeltaY) else { return nil }
        self.init(fingerDelta: Self.fingerDelta(scrollingDeltaX: event.scrollingDeltaX, inverted: inverted, rightToLeft: LoomNavigationStage.rightToLeft), at: event.timestamp)
    }

    public func advanced(by event: NSEvent?, inverted: Bool, width: CGFloat, flings: Bool) -> Self? {
        guard let event, event.type == .scrollWheel else { return aborted }
        if event.phase == .ended || event.phase == .cancelled {
            return ending(width: width, at: event.timestamp, cancelled: event.phase == .cancelled, flings: flings)
        }
        guard event.phase == .changed else { return nil }
        var result = self
        result.track(fingerDelta: Self.fingerDelta(scrollingDeltaX: event.scrollingDeltaX, inverted: inverted, rightToLeft: LoomNavigationStage.rightToLeft), at: event.timestamp)
        return result
    }
}
