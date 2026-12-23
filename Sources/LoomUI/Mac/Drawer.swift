import AppKit
import LoomCore
import LoomLayoutPlans

public enum LoomEasing {
    public static var easeOutCirc: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0, 0.55, 0.45, 1) }
    public static var easeInCirc: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0.55, 0, 1, 0.45) }
}

private extension LoomDrawerCurvePlan {
    var timingFunction: CAMediaTimingFunction {
        switch self {
        case .linear: return CAMediaTimingFunction(name: .linear)
        case .easeIn: return CAMediaTimingFunction(name: .easeIn)
        case .easeOut: return CAMediaTimingFunction(name: .easeOut)
        case .easeInOut: return CAMediaTimingFunction(name: .easeInEaseOut)
        case let .cubic(c1x, c1y, c2x, c2y): return CAMediaTimingFunction(controlPoints: c1x, c1y, c2x, c2y)
        }
    }
}

public struct LoomDrawerMotion: Equatable {
    public var duration: TimeInterval
    public var enter: CAMediaTimingFunction
    public var exit: CAMediaTimingFunction
    public var scrimEnter: CAMediaTimingFunction
    public var scrimExit: CAMediaTimingFunction

    public init(duration: TimeInterval, enter: CAMediaTimingFunction, exit: CAMediaTimingFunction, scrimEnter: CAMediaTimingFunction? = nil, scrimExit: CAMediaTimingFunction? = nil) {
        self.duration = duration.isFinite ? max(0, duration) : 0
        self.enter = enter
        self.exit = exit
        self.scrimEnter = scrimEnter ?? enter
        self.scrimExit = scrimExit ?? exit
    }

    public static func named(_ curve: String?, milliseconds: Double? = nil) -> LoomDrawerMotion {
        let plan = LoomDrawerMotionPlan.named(curve, milliseconds: milliseconds)
        return LoomDrawerMotion(
            duration: plan.duration,
            enter: plan.enter.timingFunction,
            exit: plan.exit.timingFunction,
            scrimEnter: plan.scrimEnter.timingFunction,
            scrimExit: plan.scrimExit.timingFunction
        )
    }
}

extension LoomView {
    static let liveDrawers = NSHashTable<LoomDrawer>.weakObjects()
}

private final class LoomDrawerSlot: LoomHostFramedControl {
    let view: NSView

    init(_ view: NSView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

private final class LoomDrawerSource {
    weak var drawer: LoomDrawer?
    var presented: LoomDrawer?
}

public final class LoomDrawer: LoomDrawerHost {
    public let view: LoomView
    public private(set) var content: LoomView
    public let motion: LoomDrawerMotion
    public var maximumPanelWidth: CGFloat = 304 { didSet { view.needsLayout = true } }
    public var minimumGap: CGFloat = 36 { didSet { view.needsLayout = true } }
    public var scrimOpacity: CGFloat = 0.32
    public var rightToLeft: Bool = LoomView.interfaceRightToLeft
    public var onDismiss: (() -> Void)?
    public static var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    public var isClosing: Bool { state.isClosing }
    var state = LoomDrawerState()
    private var keyMonitor: Any?
    private let source = LoomDrawerSource()

    public init(content: LoomView, motion: LoomDrawerMotion = .named(nil)) {
        self.content = content
        self.motion = motion
        let source = self.source
        view = LoomView(document: LoomPlans.drawer, frame: .zero, media: { _, _ in source.drawer.map { LoomDrawerSlot($0.content) } }, trust: .app)
        source.drawer = self
        view.wantsLayer = true
        view.backgroundToken = "clear"
        view.autoresizingMask = [.width, .height]
        view.acceptsFocus = false
        view.onHostLayout = { [weak self] in self?.layout() }
        view.hostHitTest = { [weak self] _, fallback in self?.isClosing == true ? nil : fallback() }
        view.onHostPrimaryPointer = { [weak self] event, point in self?.pointer(event, at: point) ?? false }
        view.onWindowChange = { [weak self] change in
            guard case .attachment(nil) = change else { return }
            self?.watchKeys(false)
        }
        LoomView.liveDrawers.add(self)
        render()
    }

    deinit {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
    }

    public static func hosting(_ view: NSView) -> LoomDrawer? {
        LoomView.liveDrawers.allObjects.first { $0.view === view }
    }

    public var bounds: NSRect { view.bounds }

    var geometry: DrawerGeometry {
        DrawerGeometry(size: bounds.size, maximumPanelWidth: maximumPanelWidth, minimumGap: minimumGap, rightToLeft: rightToLeft)
    }

    public var panelWidth: CGFloat { geometry.panelWidth }
    public var panelFrame: CGRect { geometry.panelFrame }

    private func render() {
        view.runtime.set("view", .record(["panels": .list([.string(state.panel)])]))
        view.updateNow()
    }

    private func layout() {
        if content.frame != panelFrame { content.frame = panelFrame }
    }

    public func present(in parent: NSView) {
        LoomView.liveDrawers.allObjects.filter { $0 !== self && $0.view.superview === parent }.forEach { $0.removeImmediately() }
        source.presented = self
        open {
            view.frame = parent.bounds
            parent.addSubview(view)
            content.frame = panelFrame
            content.layoutSubtreeIfNeeded()
        }
    }

    public func replaceContent(_ next: LoomView) {
        guard next !== content else { return }
        let transform = content.layer?.transform
        content = next
        next.frame = panelFrame
        state.replaceContent()
        render()
        if let transform { next.layer?.transform = transform }
    }

    public func dismiss() { close() }

    public func removeImmediately() { discard() }

    private func pointer(_ event: NSEvent, at point: CGPoint) -> Bool {
        let pointer: LoomDrawerPointer
        switch event.type {
        case .leftMouseDown: pointer = .down
        case .leftMouseDragged: pointer = .dragged
        case .leftMouseUp: pointer = .up
        default: return false
        }
        guard passesPointer(pointer, at: point) else { return true }
        if pointer == .dragged { view.nextResponder?.mouseDragged(with: event) } else { view.nextResponder?.mouseUp(with: event) }
        return true
    }

    func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        passesKey(event.keyCode, hasCommand: event.modifierFlags.contains(.command), sameWindow: view.window != nil && event.window === view.window) ? event : nil
    }

    func watchKeys(_ watches: Bool) {
        guard watches != (keyMonitor != nil) else { return }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = watches ? NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            return self.handleKeyDown(event)
        } : nil
    }

    func leave() {
        view.removeFromSuperview()
        let callback = onDismiss
        onDismiss = nil
        source.presented = nil
        callback?()
    }

    var motionDuration: Double { LoomDrawer.reducesMotion() ? 0 : motion.duration }

    static let slideKey = "loom.drawer.slide"
    static let scrimKey = "loom.drawer.scrim"

    func play(_ transition: LoomDrawerTransition, completion: (() -> Void)?) {
        content.wantsLayer = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let completion { CATransaction.setCompletionBlock(completion) }
        func change(_ layer: CALayer?, _ keyPath: String, key: String, _ track: LoomDrawerTransition.Track, timing: CAMediaTimingFunction, value: (CGFloat) -> Any) {
            guard let layer else { return }
            let presented = transition.entering ? nil : layer.presentation()?.value(forKeyPath: keyPath) ?? layer.value(forKeyPath: keyPath)
            let end = value(track.target)
            layer.setValue(end, forKeyPath: keyPath)
            guard transition.duration > 0 else { return }
            let animation = CABasicAnimation(keyPath: keyPath)
            animation.duration = transition.duration
            animation.fromValue = presented ?? value(track.start)
            animation.toValue = end
            animation.timingFunction = timing
            layer.add(animation, forKey: key)
        }
        change(content.layer, "transform.translation.x", key: LoomDrawer.slideKey, transition.slide, timing: transition.entering ? motion.enter : motion.exit) { $0 }
        change(view.layer, "backgroundColor", key: LoomDrawer.scrimKey, transition.scrim, timing: transition.entering ? motion.scrimEnter : motion.scrimExit) { CGColor(gray: 0, alpha: $0) }
        CATransaction.commit()
    }
}
