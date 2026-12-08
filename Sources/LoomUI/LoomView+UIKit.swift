#if os(iOS)
import LoomPlatform
import LoomCore
import UIKit.UIGestureRecognizerSubclass

@MainActor
protocol LoomTouchContact: AnyObject {
    var timestamp: TimeInterval { get }
    var tapCount: Int { get }
    var type: UITouch.TouchType { get }
    func location(in view: UIView?) -> CGPoint
}

extension UITouch: LoomTouchContact {}

#if DEBUG || LOOM_BENCH
final class LoomReplayedTouchContact: LoomTouchContact {
    weak var scroll: Element?
    var timestamp: TimeInterval
    var pointInWindow: CGPoint
    let tapCount = 1
    let type = UITouch.TouchType.direct

    init(scroll: Element, pointInWindow: CGPoint, timestamp: TimeInterval) {
        self.scroll = scroll
        self.pointInWindow = pointInWindow
        self.timestamp = timestamp
    }

    func location(in view: UIView?) -> CGPoint {
        view?.convert(pointInWindow, from: nil) ?? pointInWindow
    }
}
#endif

public struct LoomTouchPressProfile {
    public let delay: TimeInterval?
    public let tapSlop: CGFloat?

    public init(delay: TimeInterval? = nil, tapSlop: CGFloat? = nil) {
        self.delay = delay.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        self.tapSlop = tapSlop.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
    }
}

final class LoomLayoutPrefetchContacts: UIGestureRecognizer {
    private var contacts: Set<UITouch> = []
    var isDown: Bool { !contacts.isEmpty }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        contacts.formUnion(touches)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { finish(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { finish(touches) }

    private func finish(_ touches: Set<UITouch>) {
        contacts.subtract(touches)
        if contacts.isEmpty {
            state = .failed
            (view as? LoomView)?.layoutPrefetchContactEnded()
        }
    }

    override func reset() {
        let wasDown = isDown
        contacts.removeAll()
        super.reset()
        if wasDown { (view as? LoomView)?.layoutPrefetchContactEnded() }
    }
}

struct LoomIndirectScrollPan {
    let policy: LoomScrollPhysicsProfile.IndirectCatch
    private(set) var forcedBaseline: CGPoint?

    mutating func forceBegin(from state: UIGestureRecognizer.State, translation: CGPoint) -> Bool {
        guard state == .possible, policy.catchesOnScrollEvent, forcedBaseline == nil else { return false }
        forcedBaseline = translation
        return true
    }

    func travel(translation: CGPoint) -> CGPoint {
        guard let forcedBaseline else { return translation }
        return CGPoint(x: translation.x - forcedBaseline.x, y: translation.y - forcedBaseline.y)
    }

    func skipsChange(translation: CGPoint, velocity: CGFloat) -> Bool {
        policy.skipsZeroForcedChange && forcedBaseline != nil && travel(translation: translation) == .zero && velocity == 0
    }
}

class LoomScrollPanGestureRecognizer: UIPanGestureRecognizer {
    var shouldBeginHook: ((UIPanGestureRecognizer) -> Bool)?
    var defersToMultiTouchPans = false
    private var recordedOrigin: CGPoint?
    private weak var sampledTouch: UITouch?
    private var touchVelocity: LoomTouchPanVelocity?
    private var revealVelocity: LoomItemListRevealVelocity?
    private var revealTouchDown: (position: CGPoint, time: TimeInterval)?
    private weak var swallowedTouch: LoomTouchContact?
    private var catchIsDown = false
    private var originalScrollTypes: UIScrollTypeMask?
    private(set) weak var indirectScroll: Element?
    private(set) var indirectPan: LoomIndirectScrollPan?

    var touchOrigin: CGPoint? { recordedOrigin }
    var sampledVelocity: CGPoint? { touchVelocity?.value }
    var itemListRevealVelocity: CGFloat { revealVelocity?.value ?? 0 }
    private(set) var itemListTouchPosition: CGPoint?
    var hasTouchCatch: Bool { catchIsDown && swallowedTouch != nil }
    var isTrackingPan: Bool { state == .began || state == .changed }
    var hasInstalledIndirectScrollTypes: Bool { originalScrollTypes != nil }

    override var allowedScrollTypesMask: UIScrollTypeMask {
        get { super.allowedScrollTypesMask }
        set {
            if originalScrollTypes != nil { originalScrollTypes = newValue }
            else { super.allowedScrollTypesMask = newValue }
        }
    }

    func synchronizeIndirectScrollTypes(_ installed: UIScrollTypeMask) {
        if !installed.isEmpty {
            if originalScrollTypes == nil { originalScrollTypes = super.allowedScrollTypesMask }
            if super.allowedScrollTypesMask != installed { super.allowedScrollTypesMask = installed }
        } else if let originalScrollTypes {
            super.allowedScrollTypesMask = originalScrollTypes
            self.originalScrollTypes = nil
        }
    }

    func receiveIndirectScroll(in scroll: Element, policy: LoomScrollPhysicsProfile.IndirectCatch, catchMotion: () -> Bool) {
        guard state == .possible, indirectPan == nil, sampledTouch == nil else { return }
        indirectScroll = scroll
        indirectPan = LoomIndirectScrollPan(policy: policy)
        guard policy.catchesOnScrollEvent, catchMotion(),
              indirectPan?.forceBegin(from: state, translation: translation(in: view)) == true else { return }
        state = .began
    }

    func clearIndirectScroll() {
        indirectPan = nil
        indirectScroll = nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if indirectPan != nil, !touches.isEmpty { clearIndirectScroll() }
        #if DEBUG || LOOM_BENCH
        if !touches.isEmpty { (view as? LoomView)?.interruptTouchReplay() }
        #endif
        if let view = view as? LoomView, sampledTouch == nil, touches.count == 1, let touch = touches.first {
            let origin = touch.location(in: view)
            sampledTouch = touch
            revealTouchDown = (origin, touch.timestamp)
            if view.revealPanClaimsDescendants || view.hasTouchScrollProfiles {
                recordedOrigin = origin
            }
            if view.hasTouchScrollProfiles, let scroll = view.layerScrollTarget(at: origin, bouncing: view.scrollBounces),
               let profile = view.scrollPhysicsProfile(for: scroll, input: .touch), profile.releaseVelocitySource != .gesture {
                touchVelocity = LoomTouchPanVelocity(at: origin, time: event.timestamp)
            }
            if !event.buttonMask.contains(.secondary) {
                noteTouchDown(touch, modifiers: LoomInputEvent.ModifierFlags(event.modifierFlags))
            }
        } else {
            sampledTouch = nil
            touchVelocity = nil
            revealVelocity = nil
            revealTouchDown = nil
            itemListTouchPosition = nil
        }
        super.touchesBegan(touches, with: event)
    }

    func noteTouchDown(_ touch: LoomTouchContact, modifiers: LoomInputEvent.ModifierFlags = []) {
        #if DEBUG || LOOM_BENCH
        (view as? LoomView)?.interruptTouchReplay(except: touch)
        #endif
        guard !hasTouchCatch, let owner = view as? LoomView else { return }
        if swallowedTouch === touch { swallowedTouch = nil }
        guard owner.activeTouch == nil, owner.motionStopTouch == nil,
              let scroll = owner.scrollForTouchDownCatch(at: touch.location(in: owner)) else { return }
        swallowedTouch = touch
        catchIsDown = true
        owner.beginRecognizerCatch(touch, on: scroll, modifiers: modifiers)
    }

    func swallowed(_ touch: LoomTouchContact) -> Bool { swallowedTouch === touch }

    func noteTouchUp(_ touch: LoomTouchContact, scrolled: Bool) {
        guard catchIsDown, swallowed(touch) else { return }
        catchIsDown = false
        (view as? LoomView)?.endRecognizerCatch(touch, scrolled: scrolled)
    }

    func discardTouchCatch() {
        catchIsDown = false
        swallowedTouch = nil
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        finishTouchCatch(in: touches)
        super.touchesEnded(touches, with: event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        finishTouchCatch(in: touches)
        super.touchesCancelled(touches, with: event)
    }

    private func finishTouchCatch(in touches: Set<UITouch>) {
        guard let touch = swallowedTouch as? UITouch, touches.contains(touch) else { return }
        noteTouchUp(touch, scrolled: isTrackingPan)
    }

    func resetTouchCatch() {
        guard let swallowedTouch else { return }
        noteTouchUp(swallowedTouch, scrolled: (view as? LoomView)?.layerScroll?.tracking == true)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = sampledTouch, touches.contains(touch) {
            if let down = revealTouchDown {
                revealTouchDown = nil
                if (view as? LoomView)?.itemListReveal(at: down.position) == true {
                    recordedOrigin = down.position
                    revealVelocity = LoomItemListRevealVelocity(x: down.position.x, time: down.time)
                }
            }
            touchVelocity?.move(to: touch.location(in: view), at: event.timestamp)
            if revealVelocity != nil {
                for point in event.coalescedTouches(for: touch) ?? [touch] {
                    let position = point.location(in: view)
                    revealVelocity?.sample(x: position.x, time: point.timestamp)
                    itemListTouchPosition = position
                }
            }
        }
        super.touchesMoved(touches, with: event)
    }

    override func reset() {
        resetTouchCatch()
        recordedOrigin = nil
        sampledTouch = nil
        touchVelocity = nil
        revealVelocity = nil
        revealTouchDown = nil
        itemListTouchPosition = nil
        if indirectPan != nil { clearIndirectScroll() }
        super.reset()
    }
}

protocol LoomFieldEditing: UIView {
    var stringValue: String { get set }
    var placeholderAttributedString: NSAttributedString? { get set }
    var font: UIFont? { get set }
    var textColor: UIColor? { get set }
    func currentEditor() -> UIResponder?
}

typealias LoomFieldView = any LoomFieldEditing

extension LoomFieldEditing {
    var isEnabled: Bool {
        if let control = self as? UIControl { return control.isEnabled }
        if let editor = self as? UITextView { return editor.isEditable }
        return true
    }
}

protocol LoomDragTracking: UIView {
    func tracksDrag(at point: CGPoint) -> Bool
}

extension UITextField: LoomFieldEditing {}

extension LoomMultilineEditor: LoomFieldEditing {
    var stringValue: String {
        get { text }
        set { text = newValue }
    }

    var placeholderAttributedString: NSAttributedString? {
        get { attributedPlaceholder }
        set { attributedPlaceholder = newValue }
    }

    func currentEditor() -> UIResponder? {
        isFirstResponder ? self : nil
    }
}

final class LoomPanMomentum {
    let location: CGPoint
    private let x: LoomScrollMomentum
    private let y: LoomScrollMomentum
    private let start = CACurrentMediaTime()
    private var travelled = CGPoint.zero
    private(set) var began = false
    let scrollsContent: Bool
    var stop: (() -> Void)?

    init?(velocity: CGPoint, at location: CGPoint, scrollsContent: Bool) {
        x = LoomPanMomentum.model(velocity.x)
        y = LoomPanMomentum.model(velocity.y)
        guard x.durationUntilStop > 0 || y.durationUntilStop > 0 else { return nil }
        self.location = location
        self.scrollsContent = scrollsContent
    }

    private static func model(_ velocity: CGFloat) -> LoomScrollMomentum {
        let edge = Double(LoomLayerScrolling.unboundedEdge)
        return LoomScrollMomentum(initialOrigin: 0, velocity: Double(velocity), documentHeight: 2 * edge, clipHeight: 1, constrainedMinOrigin: -edge, documentOrigin: -edge, roundsToPoints: false)
    }

    func step(at time: CFTimeInterval) -> (delta: CGPoint, phase: LoomInputEvent.Phase) {
        let duration = max(x.durationUntilStop, y.durationUntilStop)
        let t = min(time - start, duration)
        let position = CGPoint(x: x.position(at: t), y: y.position(at: t))
        let delta = CGPoint(x: position.x - travelled.x, y: position.y - travelled.y)
        travelled = position
        let phase: LoomInputEvent.Phase = !began ? .began : t >= duration ? .ended : .changed
        began = true
        return (delta, phase)
    }
}

extension UIGestureRecognizer.State {
    var loomPhase: LoomInputEvent.Phase {
        switch self {
        case .began: return .began
        case .changed: return .changed
        case .ended: return .ended
        default: return .cancelled
        }
    }
}

struct LoomKeyRepeat {
    let key: LoomInputEvent
    var modifierFlags: LoomInputEvent.ModifierFlags
    weak var responder: UIResponder?
    let work: DispatchWorkItem
}

extension LoomView: UITextFieldDelegate, UITextViewDelegate, UIGestureRecognizerDelegate {
    public override class var layerClass: AnyClass { LoomRootLayer.self }

    var layoutPrefetchContactIsDown: Bool {
        activeTouch != nil || motionStopTouch != nil || layoutPrefetchContacts?.isDown == true
    }

    func configureLayoutPrefetchContacts() {
        if prefetchesBudgetedLazyListsAfterLayout != nil {
            guard layoutPrefetchContacts == nil else { return }
            let tracker = LoomLayoutPrefetchContacts()
            tracker.cancelsTouchesInView = false
            tracker.delaysTouchesBegan = false
            tracker.delaysTouchesEnded = false
            layoutPrefetchContacts = tracker
            addGestureRecognizer(tracker)
        } else if let tracker = layoutPrefetchContacts {
            layoutPrefetchContacts = nil
            removeGestureRecognizer(tracker)
        }
    }

    func prepareHost() {
        layer.addSublayer(content)
        isMultipleTouchEnabled = true
        scrollPan.addTarget(self, action: #selector(panned(_:)))
        scrollPan.delegate = self
        addGestureRecognizer(scrollPan)
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        pinch.delegate = self
        addGestureRecognizer(pinch)
        let rotation = UIRotationGestureRecognizer(target: self, action: #selector(rotated(_:)))
        rotation.delegate = self
        addGestureRecognizer(rotation)
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered(_:))))
    }

    var isLiveResizing: Bool { false }

    func postAccessibilityLayoutChange() {
        UIAccessibility.post(notification: .layoutChanged, argument: nil)
    }

    public override var frame: CGRect {
        get { super.frame }
        set { resizing { super.frame = newValue } }
    }

    public override var bounds: CGRect {
        get { super.bounds }
        set { resizing { super.bounds = newValue } }
    }

    private func resizing(_ apply: () -> Void) {
        let old = bounds.size
        apply()
        let size = bounds.size
        guard size != old, content.superlayer === layer else { return }
        if size.width != old.width, !keepsLayoutOnResize {
            textSystem.forgetWidths()
            textSystem.dropSizedBoxes()
            forgetWarmRanges()
        }
        frameSizeChanged(to: size)
    }

    public override var isHidden: Bool {
        get { super.isHidden }
        set {
            super.isHidden = newValue
            refreshHiddenInHierarchy()
        }
    }

    private func refreshHiddenInHierarchy() {
        let hidden = isHiddenOrHasHiddenAncestor
        watchHiddenAncestor(hidden)
        guard hidden != hiddenInHierarchy else { return }
        hiddenInHierarchy = hidden
        hiddenChanged(hidden)
    }

    private func watchHiddenAncestor(_ hidden: Bool) {
        var ancestor = hidden ? superview : nil
        while let view = ancestor, !view.isHidden { ancestor = view.superview }
        guard ancestor !== watchedHiddenAncestor else { return }
        watchedHiddenAncestor = ancestor
        hiddenAncestorObservation = ancestor?.observe(\.isHidden) { [weak self] _, _ in self?.refreshHiddenInHierarchy() }
    }

    public override func didMoveToSuperview() {
        super.didMoveToSuperview()
        refreshHiddenInHierarchy()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        refreshHiddenInHierarchy()
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            endMomentum()
            stopKeyRepeat()
            heldModifierKeys = []
            _ = dropHeldPress()
            activeTouch = nil
            motionStopTouch = nil
            #if DEBUG || LOOM_BENCH
            replayedTouchContact = nil
            #endif
            scrollPan.discardTouchCatch()
            scrollPan.clearIndirectScroll()
            touchScrollBrakedElement = nil
            touchRevealPan = nil
            touchRevealYieldsPan = false
            finishPhysicalTouchTracking()
        } else {
            backingPropertiesChanged()
            if hasTouchScrollProfiles { refreshIndirectScrollTypes() }
        }
        windowChanged()
        refreshHiddenInHierarchy()
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard window != nil, previousTraitCollection?.displayScale != traitCollection.displayScale || previousTraitCollection?.displayGamut != traitCollection.displayGamut else { return }
        backingPropertiesChanged()
    }

    public override var canBecomeFirstResponder: Bool {
        guard acceptsFocus else { return false }
        guard let down = deliveringPress, down.window === window else { return true }
        return pointerAllowsFocus(at: convert(down.locationInWindow, from: nil))
    }

    public func hasControl(at point: CGPoint) -> Bool {
        guard !isHidden, bounds.contains(point) else { return false }
        if hit(runtime.root, point, isInteractive) != nil { return true }
        var native = super.hitTest(point, with: nil)
        while let view = native, view !== self {
            if view is UIControl || view is UITextInput { return true }
            native = view.superview
        }
        return false
    }

    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let view = super.hitTest(point, with: event)
        if view != nil, event?.type == .touches, event?.buttonMask.contains(.secondary) != true,
           scrollPan.isEnabled, scrollForTouchDownCatch(at: point) != nil { return self }
        guard passesThroughUnpainted, view === self else { return view }
        return takesClick(at: point) ? self : nil
    }

    public func loomRuntimeWillScheduleActions(_ runtime: LoomRuntime) {
        let center = NotificationCenter.default
        let name = UIScene.didDisconnectNotification
        center.removeObserver(self, name: name, object: nil)
        center.addObserver(self, selector: #selector(timerSceneDidDisconnect(_:)), name: name, object: nil)
    }

    @objc private func timerSceneDidDisconnect(_ notification: Notification) {
        if let scene = notification.object as? UIScene, scene === window?.windowScene {
            NotificationCenter.default.removeObserver(self, name: UIScene.didDisconnectNotification, object: nil)
            runtime.cancelScheduledActions()
        }
    }

    private func pointerEvent(_ type: LoomInputEvent.EventType, _ touch: LoomTouchContact, modifiers: LoomInputEvent.ModifierFlags) -> LoomInputEvent {
        LoomInputEvent(type: type, locationInWindow: touch.location(in: nil), timestamp: touch.timestamp, window: window, clickCount: touch.tapCount, modifierFlags: modifiers)
    }

    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        #if DEBUG || LOOM_BENCH
        if !touches.isEmpty { interruptTouchReplay() }
        #endif
        guard activeTouch == nil, motionStopTouch == nil, let touch = touches.first else { return }
        let modifiers = LoomInputEvent.ModifierFlags(event?.modifierFlags ?? [])
        if event?.buttonMask.contains(.secondary) == true {
            if !contextPress(with: pointerEvent(.rightMouseDown, touch, modifiers: modifiers)) {
                passedTouches.formUnion(touches)
                super.touchesBegan(touches, with: event)
            }
            return
        }
        beginTouchContact(touch, modifiers: modifiers)
    }

    func beginTouchContact(_ touch: LoomTouchContact, modifiers: LoomInputEvent.ModifierFlags = []) {
        #if DEBUG || LOOM_BENCH
        interruptTouchReplay(except: touch)
        #endif
        guard activeTouch == nil, motionStopTouch == nil, !scrollPan.swallowed(touch) else { return }
        let coasting = isCoasting
        stopMomentum()
        if hasTouchScrollProfiles {
            let held = layerScroll?.glide.plan?.touchFlight != nil ? layerScroll?.glide.element : nil
            if let scroll = held ?? layerScrollTarget(at: touch.location(in: self), bouncing: scrollBounces),
               scrollPhysicsProfile(for: scroll, input: .touch) != nil {
                layerScrollMotion.beginTouchTracking(scroll, at: touch.timestamp)
                touchScrollTrackingElement = scroll
            }
        }
        let programmaticCatch = catchProgrammaticScroll(at: touch.location(in: self))
        if coasting || programmaticCatch != nil {
            let held = layerScroll?.glide.owned == true ? layerScroll?.glide.element : programmaticCatch
            if layerScroll?.glide.plan?.touchFlight != nil || (programmaticCatch != nil && programmaticCatch === touchScrollTrackingElement) {
                touchScrollBrakedElement = held
            }
            if let motion = layerScroll, motion.glide.owned { motion.catchScrollGlide(reason: "touch", input: .touch) }
            motionStopTouch = touch
            touchPressBegan(pointerEvent(.leftMouseDown, touch, modifiers: modifiers), catchingMomentum: true)
            touchScroll(touch, phase: .mayBegin, scrolling: held)
            return
        }
        activeTouch = touch
        touchPressBegan(pointerEvent(.leftMouseDown, touch, modifiers: modifiers))
    }

    public var lastTouchCaughtMovingContent: Bool { scrollPan.hasTouchCatch }

    func scrollForTouchDownCatch(at point: CGPoint) -> Element? {
        guard layerScroll?.glide.owned == true || activeProgrammaticScrolls > 0,
              hasTouchScrollProfiles, let scroll = layerScrollTarget(at: point, bouncing: scrollBounces),
              scrollPhysicsProfile(for: scroll, input: .touch)?.catchesOnContact == true else { return nil }
        if layerScroll?.glide.owned == true, layerScroll?.glide.element === scroll { return scroll }
        guard programmaticScrollYieldsToTouch(scroll) else { return nil }
        return (scroll.renderObject as? ScrollLayer)?.programmaticScroll == nil ? nil : scroll
    }

    func beginRecognizerCatch(_ touch: LoomTouchContact, on scroll: Element, modifiers: LoomInputEvent.ModifierFlags) {
        let catchesGlide = layerScroll?.glide.owned == true && layerScroll?.glide.element === scroll
        guard catchesGlide || programmaticScrollYieldsToTouch(scroll) else { return }
        motionStopTouch = touch
        let motion = layerScrollMotion
        motion.beginTouchTracking(scroll, at: touch.timestamp)
        touchScrollTrackingElement = scroll
        touchScrollBrakedElement = scroll
        if motion.glide.owned, motion.glide.element === scroll {
            motion.catchScrollGlide(reason: "touch-down", input: .touch, at: touch.timestamp, usingPresentation: true)
        }
        if programmaticScrollYieldsToTouch(scroll) { cancelScrollAnimation(in: scroll) }
        touchPressBegan(pointerEvent(.leftMouseDown, touch, modifiers: modifiers), catchingMomentum: true)
        if !motion.glide.owned { touchScroll(touch, phase: .mayBegin, scrolling: scroll) }
    }

    func endRecognizerCatch(_ touch: LoomTouchContact, scrolled: Bool) {
        _ = liftMotionStop(touch, scrolled: scrolled)
        layoutPrefetchContactEnded()
    }

    static let longPressSlop: CGFloat = 10
    static var scheduleTouchPressWork: (TimeInterval, DispatchWorkItem) -> Void = { delay, item in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    func touchPressBegan(_ down: LoomInputEvent, catchingMomentum: Bool = false) {
        let p = convert(down.locationInWindow, from: nil)
        clearTouchPressContact()
        if catchingMomentum {
            onTouchCatch?(p)
            return
        }
        let target = touchPressProfile.flatMap { profile in hit(runtime.root, p, isInteractive).flatMap { profile($0.0) } }
        let delay = target?.delay ?? (touchPressDelay.isFinite ? touchPressDelay : 0.15)
        touchContactPressDelay = delay
        if let slop = target?.tapSlop {
            touchTapOrigin = p
            touchTapSlop = slop
        }
        guard plugins.isEmpty, revealSession == nil, scrollPanBegins(at: p, vertically: true, horizontally: true), !pressTracksPointer(at: p) else { return deliverPress(down) }
        guard delay > 0 else { return deliverPress(down) }
        let delivery = DispatchWorkItem { [weak self] in self?.releaseHeldPress() }
        heldPress = (down, delivery)
        LoomView.scheduleTouchPressWork(delay, delivery)
    }

    func pressTracksPointer(at p: CGPoint) -> Bool {
        if let (e, _) = hit(runtime.root, p, isInteractive), [.slider, .segments, .chart, .chartPreview].contains(e.kind) { return true }
        return hit(runtime.root, p, { ($0.kind == .toggle || $0.style.onDrag != nil) && !$0.style.disabled }) != nil
    }

    private func deliverPress(_ down: LoomInputEvent) {
        deliveringPress = down
        pluginTracksPointer = false
        pointerDown(with: down)
        deliveringPress = nil
    }

    func pluginsTakePress(at p: CGPoint, event: LoomInputEvent) -> Bool {
        pluginTracksPointer = plugins.contains(where: { $0.mouseDown(self, at: p, event: event) })
        return pluginTracksPointer
    }

    func releaseHeldPress() {
        guard let down = dropHeldPress() else { return }
        deliverPress(down)
    }

    private func dropHeldPress() -> LoomInputEvent? {
        guard let held = heldPress else { return nil }
        heldPress = nil
        held.delivery.cancel()
        return held.down
    }

    @discardableResult
    private func checkTouchTapSlop(at point: CGPoint) -> Bool {
        if touchTapFailed { return false }
        guard let origin = touchTapOrigin, let slop = touchTapSlop,
              hypot(point.x - origin.x, point.y - origin.y) > slop else { return true }
        touchTapFailed = true
        let layer = pressed?.style.pressColor != nil ? pressed?.renderObject as? CALayer : nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if dropHeldPress() == nil { cancelPointer(at: point) }
        layer?.removeAnimation(forKey: "backgroundColor")
        CATransaction.commit()
        return false
    }

    private func clearTouchPressContact() {
        touchTapFailed = false
        touchTapOrigin = nil
        touchTapSlop = nil
        touchContactPressDelay = nil
    }

    func touchPressMoved(_ drag: LoomInputEvent) {
        guard checkTouchTapSlop(at: convert(drag.locationInWindow, from: nil)), heldPress == nil else { return }
        pointerDragged(with: drag)
    }

    func touchPressEnded(_ up: LoomInputEvent) {
        defer { clearTouchPressContact() }
        guard checkTouchTapSlop(at: convert(up.locationInWindow, from: nil)) else { return }
        releaseHeldPress()
        let scrubbed = chartScrubTracking?.element
        pointerUp(with: up)
        (scrubbed?.renderObject as? ChartLayer)?.hover(at: nil)
    }

    func touchPressCancelled(at p: CGPoint) {
        defer { clearTouchPressContact() }
        guard !touchTapFailed, dropHeldPress() == nil else { return }
        cancelPointer(at: p)
    }

    func cancelTouchPressForPan(at p: CGPoint) {
        guard activeTouch != nil || heldPress != nil else { return }
        touchPressCancelled(at: p)
        if activeTouch?.type == .direct { endHover() }
        activeTouch = nil
    }

    func cancelItemListRevealPress(on row: Element, at p: CGPoint) {
        func belongsToRow(_ candidate: Element?) -> Bool {
            var element = candidate
            while let current = element {
                if current === row { return true }
                element = current.parent
            }
            return false
        }
        let pressedLayer = belongsToRow(pressed) ? pressed?.renderObject as? CALayer : nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if activeTouch != nil || heldPress != nil {
            cancelTouchPressForPan(at: p)
        } else if belongsToRow(pressed) || belongsToRow(pressElement) {
            touchPressCancelled(at: p)
        }
        pressedLayer?.removeAnimation(forKey: "backgroundColor")
        if row.style.pressColor != nil { (row.renderObject as? CALayer)?.removeAnimation(forKey: "backgroundColor") }
        CATransaction.commit()
    }

    func cancelImmediatePressForScroll() {
        guard (touchContactPressDelay ?? touchPressDelay) <= 0, let activeTouch else { return }
        cancelTouchPressForPan(at: activeTouch.location(in: self))
    }

    private func passedOn(_ touches: Set<UITouch>, ending: Bool) -> Set<UITouch> {
        let passed = touches.intersection(passedTouches)
        if ending { passedTouches.subtract(passed) }
        return passed
    }

    private var isCoasting: Bool {
        momentum?.scrollsContent == true || layerScroll?.glide.owned == true
    }

    private func touchScroll(_ touch: LoomTouchContact, phase: LoomInputEvent.Phase, scrolling target: Element?) {
        let event = LoomInputEvent(type: .scrollWheel, locationInWindow: touch.location(in: nil), timestamp: ProcessInfo.processInfo.systemUptime, window: window, phase: phase)
        if let scroll = touchScrollBrakedElement, let samplePhase = phase.scrollDragPhase {
            let sample = LoomScrollDragSample(translation: .zero, velocity: .zero, time: touch.timestamp, phase: samplePhase)
            touchScrollPanSample = sample
            defer { touchScrollPanSample = nil }
            _ = layerScroll?.wheel(event, at: touch.location(in: self), scrolling: scroll)
            return
        }
        _ = layerScroll?.wheel(event, at: touch.location(in: self), scrolling: target)
    }

    private func liftMotionStop(_ touch: LoomTouchContact, scrolled: Bool) -> Bool {
        guard motionStopTouch === touch else { return false }
        motionStopTouch = nil
        if !scrolled, !scrollPan.swallowed(touch) || layerScroll?.glide.owned != true {
            touchScroll(touch, phase: .cancelled, scrolling: nil)
        }
        if !scrolled { finishPhysicalTouchTracking() }
        touchScrollBrakedElement = nil
        return true
    }

    private func finishPhysicalTouchTracking() {
        if let scroll = touchScrollTrackingElement { layerScroll?.endTouchTracking(scroll) }
        touchScrollTrackingElement = nil
    }

    public override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        let passed = passedOn(touches, ending: false)
        if !passed.isEmpty { super.touchesMoved(passed, with: event) }
        if let touch = motionStopTouch as? UITouch, touches.contains(touch) { return }
        guard let activeTouch = activeTouch as? UITouch, touches.contains(activeTouch) else { return }
        if touchTapSlop != nil, let samples = event?.coalescedTouches(for: activeTouch) {
            for sample in samples where !checkTouchTapSlop(at: sample.location(in: self)) { return }
        }
        touchPressMoved(pointerEvent(.leftMouseDragged, activeTouch, modifiers: LoomInputEvent.ModifierFlags(event?.modifierFlags ?? [])))
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let passed = passedOn(touches, ending: true)
        if !passed.isEmpty { super.touchesEnded(passed, with: event) }
        guard let touch = (motionStopTouch ?? activeTouch) as? UITouch, touches.contains(touch) else { return }
        endTouchContact(touch, modifiers: LoomInputEvent.ModifierFlags(event?.modifierFlags ?? []))
    }

    func endTouchContact(_ touch: LoomTouchContact, modifiers: LoomInputEvent.ModifierFlags = []) {
        guard !scrollPan.swallowed(touch) else { return }
        defer { layoutPrefetchContactEnded() }
        if liftMotionStop(touch, scrolled: false) { return }
        guard activeTouch === touch else { return }
        touchPressEnded(pointerEvent(.leftMouseUp, touch, modifiers: modifiers))
        finishPhysicalTouchTracking()
        activeTouch = nil
        if touch.type == .direct { endHover() }
    }

    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        let passed = passedOn(touches, ending: true)
        if !passed.isEmpty { super.touchesCancelled(passed, with: event) }
        guard let touch = (motionStopTouch ?? activeTouch) as? UITouch, touches.contains(touch) else { return }
        cancelTouchContact(touch)
    }

    private func cancelTouchContact(_ touch: LoomTouchContact) {
        guard !scrollPan.swallowed(touch), activeTouch === touch || motionStopTouch === touch else { return }
        defer { layoutPrefetchContactEnded() }
        if liftMotionStop(touch, scrolled: scrollPan.isTrackingPan) { return }
        touchPressCancelled(at: touch.location(in: self))
        if !scrollPan.isTrackingPan { finishPhysicalTouchTracking() }
        activeTouch = nil
        if touch.type == .direct { endHover() }
    }

    #if DEBUG || LOOM_BENCH
    fileprivate func interruptTouchReplay(except contact: LoomTouchContact? = nil) {
        guard let replay = replayedTouchContact, replay !== contact else { return }
        replayedTouchContact = nil
        scrollPan.noteTouchUp(replay, scrolled: false)
        if scrollPan.swallowed(replay) { scrollPan.discardTouchCatch() }
        cancelTouchContact(replay)
    }

    @_spi(LoomBench) @discardableResult
    public func replayTouchContact(in scroll: Element? = nil, phase: LoomInputEvent.Phase, location: CGPoint?, timestamp: TimeInterval) -> Bool {
        guard timestamp.isFinite else { return false }
        if let location, !location.x.isFinite || !location.y.isFinite { return false }
        switch phase {
        case .began:
            guard replayedTouchContact == nil, activeTouch == nil, motionStopTouch == nil, window != nil,
                  scrollPan.view === self, scrollPan.isEnabled, !scrollPan.isTrackingPan, let location, bounds.contains(location),
                  let target = layerScrollTarget(at: location, bouncing: scrollBounces),
                  scroll == nil || scroll === target, target.rendered,
                  scrollForTouchDownCatch(at: location) != nil || hitTest(location, with: nil) === self else { return false }
            let touch = LoomReplayedTouchContact(scroll: target, pointInWindow: convert(location, to: nil), timestamp: timestamp)
            replayedTouchContact = touch
            scrollPan.noteTouchDown(touch)
            if replayedTouchContact === touch { beginTouchContact(touch) }
            return true
        case .ended, .cancelled:
            guard let touch = replayedTouchContact, scroll == nil || touch.scroll === scroll, timestamp >= touch.timestamp else { return false }
            replayedTouchContact = nil
            touch.timestamp = timestamp
            if let location { touch.pointInWindow = convert(location, to: nil) }
            scrollPan.noteTouchUp(touch, scrolled: scrollPan.isTrackingPan)
            if phase == .ended { endTouchContact(touch) } else { cancelTouchContact(touch) }
            return true
        default:
            return false
        }
    }
    #endif

    func cancelPointer(at p: CGPoint) {
        LoomOpeningPress.cancel(from: self)
        windowPointerPress = nil
        pressEnd(at: p)
        endGlassPress(animated: true)
        _ = layerScroll?.scrollerMouseUp(at: p)
        if let s = revealSession { releaseRevealPress(s) }
        if let e = segmentsTracking {
            segmentsTracking = nil
            (e.renderObject as? SegmentsLayer)?.cancelTracking()
        }
        if let e = chartPreviewTracking {
            chartPreviewTracking = nil
            (e.renderObject as? ChartPreviewLayer)?.endDrag()
        }
        if let tracking = chartScrubTracking {
            chartScrubTracking = nil
            (tracking.element.renderObject as? ChartLayer)?.hover(at: nil)
        }
        chartLegendLongPress?.cancel()
        chartLegendLongPress = nil
        chartLegendPressed = nil
        if let e = dragging {
            if let b = e.renderObject as? BarLayer, let bar = b.linear, bar.scrubbing != nil { bar.scrub(nil, bounds: b.bounds, scale: b.contentsScale) }
            if e.style.lineWidth != nil || (e.style.knob != nil && !e.style.vertical) { scrub(e, "end", nil) }
        }
        dragging = nil
        knobGrab = nil
        dropToggle()
        pressedSpoiler = nil
        pressedLink = nil
        if textSelection.anchor != nil { clearTextSelection() }
        if pluginTracksPointer, !plugins.isEmpty { _ = plugins.contains(where: { $0.mouseCancelled(self, at: p) }) }
        pluginTracksPointer = false
        dragGesture = nil
        cancelReorder(revert: true)
        firedLongPress = false
        cancelPressForReorder()
    }

    func tracksPointer(_ pan: UIPanGestureRecognizer) -> Bool {
        if pluginTracksPointer || dragGesture != nil || layerScroll?.knobDrag != nil { return true }
        if reorder?.active == true { return true }
        let t = pan.translation(in: self)
        let horizontal = abs(t.x) > abs(t.y)
        if let e = dragging { return e.style.vertical != horizontal }
        return horizontal && (segmentsTracking != nil || chartPreviewTracking != nil || chartScrubTracking != nil || toggleDrag != nil)
    }

    func takesPan(_ pan: UIPanGestureRecognizer) -> Bool {
        if !plugins.isEmpty || revealSession != nil { return true }
        let now = pan.location(in: self)
        if let scrollPan = pan as? LoomScrollPanGestureRecognizer, let origin = scrollPan.touchOrigin {
            let position = scrollPan.itemListTouchPosition ?? now
            let horizontal = abs(position.x - origin.x) > abs(position.y - origin.y)
            if horizontal, revealPanClaimsDescendants {
                return scrollPanBegins(at: origin, vertically: false, horizontally: true)
            }
            if horizontal, revealElement(at: origin) != nil { return true }
            if !horizontal, usesTouchScroll(at: origin) { return true }
        }
        let t = pan.translation(in: self)
        let horizontal = abs(t.x) > abs(t.y)
        return scrollPanBegins(at: CGPoint(x: now.x - t.x, y: now.y - t.y), vertically: !horizontal, horizontally: horizontal)
    }

    private func usesTouchScroll(at p: CGPoint) -> Bool {
        guard hasTouchScrollProfiles, let target = layerScrollTarget(at: p, bouncing: scrollBounces) else { return false }
        return scrollPhysicsProfile(for: target, input: .touch) != nil
    }

    var hasTouchScrollProfiles: Bool { scrollPhysics != nil || touchScrollConfiguration != nil }

    private func usesBlendedRevealVelocity(at p: CGPoint) -> Bool {
        guard hasTouchScrollProfiles, let target = layerScrollTarget(at: p, bouncing: scrollBounces),
              let profile = scrollPhysicsProfile(for: target, input: .touch) else { return false }
        return profile.usesLastMovesVelocityForReveal ?? (profile.releaseVelocitySource != .gesture)
    }

    private func scrollPanBegins(at p: CGPoint, vertically: Bool, horizontally: Bool) -> Bool {
        if runtime.scrollHandlers, scrollHandler(at: p) != nil { return true }
        if runtime.hasSwallowsScroll, topmostHit(at: p, hasGuard: { $0.style.swallowsScroll }) { return true }
        if vertically, layerScrollTarget(at: p) != nil { return true }
        if vertically, usesTouchScroll(at: p) { return true }
        guard horizontally else { return false }
        return horizontalScroll(at: p) != nil || revealElement(at: p) != nil
            || hit(runtime.root, p, { $0.style.onSwipe != nil || ($0.kind == .hscroll && $0.style.pager) }) != nil
    }

    public override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if let pan = gestureRecognizer as? UIPanGestureRecognizer {
            if pan === steppedScrollPan {
                let location = pan.location(in: self)
                guard let scroll = layerScrollTarget(at: location), handlesSteppedScroll(in: scroll) else { return false }
                return allowsUIKitScrollPan(pan, input: .wheel, target: scroll)
            }
            if tracksPointer(pan) { return false }
            if pan === scrollPan {
                let allowed = scrollPan.indirectPan != nil || allowsUIKitScrollPan(pan)
                let takes = allowed && (scrollPanArbitrates(pan) ?? (scrollPan.indirectPan != nil || takesPan(pan)))
                if !takes { releaseHeldPress() }
                return takes
            }
        }
        if gestureRecognizer.view === self, gestureRecognizer is UIPinchGestureRecognizer || gestureRecognizer is UIRotationGestureRecognizer { return runtime.pinchHandlers }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        gestureRecognizer !== steppedScrollPan && (gestureRecognizer !== scrollPan || !nativeTracksDrag(from: touch.view, at: touch.location(in: nil)))
    }

    private func handlesSteppedScroll(in scroll: Element) -> Bool {
        scrollPhysics?(scroll, .wheel) != nil
    }

    func refreshIndirectScrollTypes() {
        guard #available(iOS 13.4, *) else { return }
        let scrolls = renderer.scrolls.values.filter { $0.kind == .scroll }
        let legacyWheel = scrolls.contains {
            touchScrollConfiguration?($0)?.indirectInput != nil && !handlesSteppedScroll(in: $0)
        }
        let precise = scrolls.contains { scrollPhysicsProfile(for: $0, input: .precisePointer) != nil }
        let stepped = scrolls.contains { handlesSteppedScroll(in: $0) }
        scrollPan.synchronizeIndirectScrollTypes(legacyWheel ? .all : precise ? .continuous : [])
        if stepped, steppedScrollPan == nil {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(pannedSteppedScroll(_:)))
            pan.allowedScrollTypesMask = .discrete
            pan.delegate = self
            addGestureRecognizer(pan)
            steppedScrollPan = pan
        } else if !stepped, let pan = steppedScrollPan {
            steppedScrollPan = nil
            removeGestureRecognizer(pan)
        }
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
        gestureRecognizer === scrollPan && other === steppedScrollPan && scrollPan.allowedScrollTypesMask == .all
    }

    @available(iOS 13.4, *)
    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive event: UIEvent) -> Bool {
        if gestureRecognizer === steppedScrollPan {
            guard event.type == .scroll,
                  let scroll = layerScrollTarget(at: gestureRecognizer.location(in: self), bouncing: scrollBounces) else { return false }
            return handlesSteppedScroll(in: scroll)
        }
        guard gestureRecognizer === scrollPan, event.type == .scroll, scrollPan.state == .possible else { return true }
        let location = scrollPan.location(in: self)
        guard let scroll = layerScrollTarget(at: location, bouncing: scrollBounces),
              let profile = scrollPhysicsProfile(for: scroll, input: .precisePointer),
              allowsUIKitScrollPan(scrollPan, input: .precisePointer, target: scroll) else { return false }
        scrollPan.receiveIndirectScroll(in: scroll, policy: profile.indirectCatch) { [self] in
            let catchesGlide = layerScroll?.glide.owned == true && layerScroll?.glide.element === scroll
            let catchesNavigation = (scroll.renderObject as? ScrollLayer)?.programmaticScroll != nil
                && programmaticScrollYieldsToTouch(scroll)
            guard catchesGlide || catchesNavigation else { return false }
            if catchesGlide {
                if profile.flickStreak { layerScroll?.beginTouchTracking(scroll, at: event.timestamp) }
                layerScroll?.catchScrollGlide(reason: "indirect-catch", input: .precisePointer, at: event.timestamp, usingPresentation: true)
            }
            if catchesNavigation { cancelScrollAnimation(in: scroll) }
            return true
        }
        return true
    }

    @objc private func pannedSteppedScroll(_ pan: UIPanGestureRecognizer) {
        guard pan.state == .began || pan.state == .changed else { return }
        let delta = pan.translation(in: self)
        pan.setTranslation(.zero, in: self)
        let event = LoomInputEvent(type: .scrollWheel, locationInWindow: pan.location(in: nil), timestamp: LoomFrameClock.now(),
                                   window: window, scrollingDeltaX: delta.x, scrollingDeltaY: delta.y)
        steppedScrollDispatching = true
        defer { steppedScrollDispatching = false }
        scrollWheel(with: event, at: pan.location(in: self))
    }

    func nativeTracksDrag(from hit: UIView?, at location: CGPoint) -> Bool {
        var view = hit
        while let v = view, v !== self {
            if let tracking = v as? LoomDragTracking, tracking.tracksDrag(at: v.convert(location, from: nil)) { return true }
            view = v.superview
        }
        return false
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        let pair = [gestureRecognizer, other]
        guard pair.allSatisfy({ $0.view === self }) else { return false }
        let zooms = pair.filter { $0 is UIPinchGestureRecognizer || $0 is UIRotationGestureRecognizer }.count
        return zooms == 2 || (zooms == 1 && pair.contains { $0 === scrollPan } && runtime.pinchHandlers)
    }

    @objc func panned(_ pan: UIPanGestureRecognizer) {
        if pan === scrollPan, let indirect = scrollPan.indirectPan {
            if let scroll = scrollPan.indirectScroll { panIndirectScroll(pan, input: indirect, in: scroll) }
            return
        }
        var phase = pan.state.loomPhase
        if phase == .began {
            touchScrollCancelledByHost = false
            touchScrollPanOwnsScroll = false
            touchRevealPan = nil
            pendingTouchRevealPan = nil
            touchRevealYieldsPan = false
            stopMomentum()
        } else if touchScrollCancelledByHost {
            return
        }
        let translation = pan.translation(in: self)
        let touchVelocity = hasTouchScrollProfiles ? pan.velocity(in: self) : nil
        let recognizer = pan as? LoomScrollPanGestureRecognizer
        let pagerOrigin = recognizer?.touchOrigin
        let recordedOrigin = phase == .began ? pagerOrigin : nil
        var origin: CGPoint?
        var initialTravel = translation
        if phase == .began, recordedOrigin != nil || touchVelocity != nil || revealPanClaimsDescendants {
            let position = recognizer?.itemListTouchPosition ?? pan.location(in: self)
            if let recordedOrigin {
                origin = recordedOrigin
                initialTravel = CGPoint(x: position.x - recordedOrigin.x, y: position.y - recordedOrigin.y)
            } else {
                origin = CGPoint(x: position.x - translation.x, y: position.y - translation.y)
            }
        }
        var replayRevealStart = false
        if phase == .began, let origin, let row = touchRevealRow(at: origin), case let .record(options) = row.style.reveal {
            let itemList = isItemListReveal(row)
            let smallStart = max(abs(initialTravel.x), abs(initialTravel.y)) <= Self.longPressSlop
            let blendedEdge = !itemList && smallStart && recordedOrigin != nil && !revealPanClaimsDescendants
                && usesBlendedRevealVelocity(at: origin)
                && (options["edge"]?.asDouble ?? 0) > 0
            if (itemList || blendedEdge),
               !runtime.scrollHandlers || scrollHandler(at: origin) == nil,
               !runtime.hasSwallowsScroll || !topmostHit(at: origin, hasGuard: { $0.style.swallowsScroll }),
               !revealPanYields(at: origin, horizontalTravel: initialTravel.x) {
                pendingTouchRevealPan = LoomPendingTouchRevealPan(origin: origin, row: row, itemList: itemList, travel: initialTravel)
            }
        }
        if var pending = pendingTouchRevealPan {
            if phase == .ended || phase == .cancelled {
                pendingTouchRevealPan = nil
                finishPhysicalTouchTracking()
                return
            }
            if phase == .changed {
                let position = recognizer?.itemListTouchPosition ?? pan.location(in: self)
                pending.travel = CGPoint(x: position.x - pending.origin.x, y: position.y - pending.origin.y)
            }
            let x = abs(pending.travel.x), y = abs(pending.travel.y)
            let horizontal = x > y && (pending.itemList ? x >= LoomItemListRevealTravel.threshold : x > Self.longPressSlop)
            let vertical = y >= x && y > Self.longPressSlop
            if !horizontal && !vertical {
                if pending.itemList, !pending.cancelledPress, x > Self.longPressSlop, x > y, let row = pending.row {
                    cancelItemListRevealPress(on: row, at: pending.origin)
                    pending.cancelledPress = true
                }
                pendingTouchRevealPan = pending
                return
            }
            pendingTouchRevealPan = nil
            replayRevealStart = horizontal && !pending.itemList
            phase = .began
            origin = pending.origin
            initialTravel = pending.travel
        }
        let itemListPan = abs(initialTravel.x) > abs(initialTravel.y) && origin.map { itemListReveal(at: $0) } == true
        let revealStart = (revealPanClaimsDescendants || itemListPan) ? origin : nil
        if let revealStart, abs(initialTravel.x) > abs(initialTravel.y),
           revealPanYields(at: revealStart, horizontalTravel: initialTravel.x) {
            touchRevealYieldsPan = true
        }
        let verticalTouchOrigin = origin.flatMap { start in
            abs(initialTravel.y) > abs(initialTravel.x) && usesTouchScroll(at: start) ? start : nil
        }
        let delta = phase == .began ? (verticalTouchOrigin == nil && !replayRevealStart ? .zero : initialTravel) : translation
        pan.setTranslation(.zero, in: self)
        let location = pan.location(in: nil)
        let coasts = phase == .ended && !settlesWithoutMomentum
        let feedsLayerScroll = layerScroll?.tracking == true
        touchScrollReleaseVelocityY = phase == .ended ? -pan.velocity(in: self).y : nil
        let time = touchVelocity == nil ? ProcessInfo.processInfo.systemUptime : layerScroll?.glide.now?() ?? ProcessInfo.processInfo.systemUptime
        if let touchVelocity, let samplePhase = phase.scrollDragPhase {
            if phase == .began {
                touchRecognizerTranslation = .zero
                touchScrollTranslation = CGPoint(x: initialTravel.x - translation.x, y: initialTravel.y - translation.y)
                touchScrollHysteresis = CGPoint(x: copysign(min(abs(initialTravel.x), 10), initialTravel.x),
                                                y: copysign(min(abs(initialTravel.y), 10), initialTravel.y))
            }
            touchScrollTranslation.x += translation.x
            touchScrollTranslation.y += translation.y
            touchRecognizerTranslation.x += translation.x
            touchRecognizerTranslation.y += translation.y
            let travel = CGPoint(x: touchScrollTranslation.x - touchScrollHysteresis.x, y: touchScrollTranslation.y - touchScrollHysteresis.y)
            let sample = LoomScrollDragSample(translation: travel, velocity: touchVelocity, time: time, phase: samplePhase,
                                             lastMovesVelocity: recognizer?.sampledVelocity, gestureTranslation: touchRecognizerTranslation)
            touchScrollPanSample = sample
            if phase == .began { touchScrollPanStart = sample }
        }
        defer {
            touchScrollReleaseVelocityY = nil
            touchScrollPanSample = nil
            if phase == .ended || phase == .cancelled {
                touchScrollPanStart = nil
                touchRevealYieldsPan = false
                finishPhysicalTouchTracking()
            }
        }
        let event = LoomInputEvent(type: .scrollWheel, locationInWindow: location, timestamp: time, window: window, phase: phase, scrollingDeltaX: delta.x, scrollingDeltaY: delta.y)
        if touchRevealYieldsPan {
            scrollWheel(with: event, at: origin ?? convert(location, from: nil), allowsReveal: false, pagerOrigin: pagerOrigin)
        } else if let verticalTouchOrigin {
            scrollWheel(with: event, at: verticalTouchOrigin, allowsReveal: true, pagerOrigin: pagerOrigin)
        } else {
            if routeTouchRevealPan(pan, from: revealStart, translation: initialTravel, event: event) { return }
            let revealOrigin = replayRevealStart ? origin : recordedOrigin
            scrollWheel(with: event, at: convert(location, from: nil), allowsReveal: true, revealOrigin: revealOrigin, pagerOrigin: pagerOrigin)
        }
        if coasts && !touchScrollPanOwnsScroll { startMomentum(pan.velocity(in: self), at: location, scrollsContent: !feedsLayerScroll) }
    }

    private func panIndirectScroll(_ pan: UIPanGestureRecognizer, input: LoomIndirectScrollPan, in scroll: Element) {
        let phase = pan.state.loomPhase
        guard let samplePhase = phase.scrollDragPhase else { return }
        if phase == .began {
            touchScrollCancelledByHost = false
            stopMomentum()
        } else if touchScrollCancelledByHost {
            return
        }
        let translation = pan.translation(in: self)
        let velocity = pan.velocity(in: self)
        if phase == .changed, input.skipsChange(translation: translation, velocity: velocity.y) { return }
        let time = layerScroll?.glide.now?() ?? ProcessInfo.processInfo.systemUptime
        let travel = input.travel(translation: translation)
        let sample = LoomScrollDragSample(translation: travel, velocity: velocity, time: time, phase: samplePhase,
                                         input: .precisePointer, gestureTranslation: travel)
        touchScrollPanSample = sample
        touchScrollPanOwnsScroll = false
        if phase == .began { touchScrollPanStart = sample }
        defer {
            touchScrollPanSample = nil
            touchScrollPanOwnsScroll = false
            if phase == .ended || phase == .cancelled { touchScrollPanStart = nil }
        }
        let event = LoomInputEvent(type: .scrollWheel, locationInWindow: pan.location(in: nil), timestamp: time, window: window,
                                   phase: phase, scrollingDeltaX: travel.x, scrollingDeltaY: travel.y)
        if scroll.rendered, shouldScroll?(event) ?? true { _ = layerScrollMotion.wheel(event, at: pan.location(in: self), scrolling: scroll) }
    }

    public func cancelUserScroll(in scroll: Element) {
        let offset = scroll.scrollOffset.y
        scrollPan.isEnabled = false
        scrollPan.isEnabled = true
        touchScrollCancelledByHost = true
        stopMomentum()
        let motion = layerScrollMotion
        motion.cancelTracking(scroll)
        motion.place(scroll, offset)
    }

    private var settlesWithoutMomentum: Bool {
        if case .tracking = revealWheelGesture { return true }
        return swipeTarget != nil || paging.isPaging
    }

    func passScrollWheel(_ event: LoomInputEvent) {
        if !event.momentumPhase.isEmpty {
            endMomentum()
        } else if event.phase == .began || event.phase == .changed {
            scrollPan.isEnabled = false
            scrollPan.isEnabled = true
        }
    }

    private func startMomentum(_ velocity: CGPoint, at location: CGPoint, scrollsContent: Bool) {
        endMomentum()
        guard let m = LoomPanMomentum(velocity: velocity, at: location, scrollsContent: scrollsContent) else { return }
        momentum = m
        m.stop = loomScrollFrames { [weak self, weak m] _ in
            guard let self, let m else { return }
            self.stepMomentum(m)
        }
    }

    private func stepMomentum(_ m: LoomPanMomentum) {
        let (delta, step) = m.step(at: CACurrentMediaTime())
        let phase: LoomInputEvent.Phase = step == .ended && layerScroll?.glide.owned == true ? .changed : step
        pointerScrolled(with: LoomInputEvent(type: .scrollWheel, locationInWindow: m.location, timestamp: ProcessInfo.processInfo.systemUptime, window: window, momentumPhase: phase, scrollingDeltaX: delta.x, scrollingDeltaY: delta.y))
        if phase == .ended, momentum === m { endMomentum() }
    }

    private func endMomentum() {
        momentum?.stop?()
        momentum = nil
    }

    private func stopMomentum() {
        guard let m = momentum else { return }
        endMomentum()
        guard m.began else { return }
        pointerScrolled(with: LoomInputEvent(type: .scrollWheel, locationInWindow: m.location, timestamp: ProcessInfo.processInfo.systemUptime, window: window, momentumPhase: .ended))
    }

    @objc func pinched(_ pinch: UIPinchGestureRecognizer) {
        let event = LoomInputEvent(type: .magnify, locationInWindow: pinch.location(in: nil), timestamp: ProcessInfo.processInfo.systemUptime, window: window, phase: pinch.state.loomPhase, magnification: pinch.scale - 1)
        pinch.scale = 1
        _ = magnifyGesture(with: event)
    }

    @objc private func rotated(_ rotation: UIRotationGestureRecognizer) {
        let event = LoomInputEvent(type: .rotate, locationInWindow: rotation.location(in: nil), timestamp: ProcessInfo.processInfo.systemUptime, window: window, phase: rotation.state.loomPhase, rotation: Float(-rotation.rotation * 180 / .pi))
        rotation.rotation = 0
        _ = rotateGesture(with: event)
    }

    @objc private func hovered(_ recognizer: UIHoverGestureRecognizer) {
        switch recognizer.state {
        case .began, .changed:
            let p = recognizer.location(in: self)
            withPointerHits(at: p) { hover(at: p) }
        default:
            endHover()
        }
    }

    private var typesInChild: Bool {
        guard let first = window?.firstResponder else { return false }
        return first !== self && first is UIKeyInput
    }

    public override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        trackModifiers(presses, down: true)
        guard !typesInChild else { return super.pressesBegan(presses, with: event) }
        var passed: Set<UIPress> = []
        for press in presses {
            guard let key = keyEvent(press, .keyDown) else {
                passed.insert(press)
                continue
            }
            if !keyPressBegan(key) { passed.insert(press) }
        }
        if !passed.isEmpty { super.pressesBegan(passed, with: event) }
    }

    static let modifierKeys: [UIKeyboardHIDUsage: UIKeyModifierFlags] = [
        .keyboardLeftShift: .shift, .keyboardRightShift: .shift, .keyboardLeftControl: .control, .keyboardRightControl: .control,
        .keyboardLeftAlt: .alternate, .keyboardRightAlt: .alternate, .keyboardLeftGUI: .command, .keyboardRightGUI: .command, .keyboardCapsLock: [],
    ]

    private static let heldModifiers: LoomInputEvent.ModifierFlags = [.capsLock, .shift, .control, .option, .command]

    private func trackModifiers(_ presses: Set<UIPress>, down: Bool) {
        for press in presses {
            guard let key = press.key else { continue }
            if LoomView.modifierKeys[key.keyCode] != nil {
                modifierKeyChanged(key.keyCode, down: down, flags: key.modifierFlags)
            } else if down {
                keepHeldModifiers(in: key.modifierFlags)
            }
        }
    }

    func keepHeldModifiers(in flags: UIKeyModifierFlags) {
        heldModifierKeys = heldModifierKeys.filter { flags.contains(LoomView.modifierKeys[$0] ?? []) }
    }

    func modifierKeyChanged(_ code: UIKeyboardHIDUsage, down: Bool, flags: UIKeyModifierFlags) {
        guard let flag = LoomView.modifierKeys[code] else { return }
        if down { heldModifierKeys.insert(code) } else { heldModifierKeys.remove(code) }
        let held = heldModifierKeys.reduce(into: UIKeyModifierFlags()) { $0.formUnion(LoomView.modifierKeys[$1] ?? []) }
        keyModifiersChanged(LoomInputEvent.ModifierFlags((down ? flags.union(flag) : flags.subtracting(flag)).union(held)))
    }

    func keyModifiersChanged(_ flags: LoomInputEvent.ModifierFlags) {
        guard let held = keyRepeat?.modifierFlags else { return }
        keyRepeat?.modifierFlags = held.subtracting(LoomView.heldModifiers).union(flags.intersection(LoomView.heldModifiers))
    }

    static let keyRepeatDelay: TimeInterval = 0.4
    static let keyRepeatInterval: TimeInterval = 0.05
    static var scheduleKeyRepeat: (TimeInterval, DispatchWorkItem) -> Void = { delay, item in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    func keyPressBegan(_ key: LoomInputEvent) -> Bool {
        stopKeyRepeat()
        let responder = window?.firstResponder
        guard takesKey(key) else { return false }
        repeatKey(key, modifierFlags: key.modifierFlags, to: responder, after: LoomView.keyRepeatDelay)
        return true
    }

    func keyPressEnded(_ key: LoomInputEvent) -> Bool {
        if keyRepeat?.key.keyCode == key.keyCode { stopKeyRepeat() }
        return keyReleased(key)
    }

    func stopKeyRepeat() {
        keyRepeat?.work.cancel()
        keyRepeat = nil
    }

    private func takesKey(_ key: LoomInputEvent) -> Bool {
        keyPressed(key)
        defer { passedKey = nil }
        return passedKey !== key
    }

    private func repeatKey(_ key: LoomInputEvent, modifierFlags: LoomInputEvent.ModifierFlags, to responder: UIResponder?, after delay: TimeInterval) {
        let work = DispatchWorkItem { [weak self] in self?.fireKeyRepeat() }
        keyRepeat = LoomKeyRepeat(key: key, modifierFlags: modifierFlags, responder: responder, work: work)
        LoomView.scheduleKeyRepeat(delay, work)
    }

    private func fireKeyRepeat() {
        guard let held = keyRepeat else { return }
        keyRepeat = nil
        guard let window, let responder = held.responder, window.firstResponder === responder else { return }
        let key = held.key
        let next = LoomInputEvent(type: .keyDown, locationInWindow: .zero, timestamp: ProcessInfo.processInfo.systemUptime, window: window, modifierFlags: held.modifierFlags, keyCode: key.keyCode, characters: key.characters, charactersIgnoringModifiers: key.charactersIgnoringModifiers, isARepeat: true)
        if takesKey(next) { repeatKey(key, modifierFlags: held.modifierFlags, to: responder, after: LoomView.keyRepeatInterval) }
    }

    public override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        trackModifiers(presses, down: false)
        let passed = unreleased(presses)
        if !passed.isEmpty { super.pressesEnded(passed, with: event) }
    }

    public override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        trackModifiers(presses, down: false)
        let passed = unreleased(presses)
        if !passed.isEmpty { super.pressesCancelled(passed, with: event) }
    }

    private func unreleased(_ presses: Set<UIPress>) -> Set<UIPress> {
        guard !typesInChild else { return presses }
        return presses.filter { press in
            guard let key = keyEvent(press, .keyUp) else { return true }
            return !keyPressEnded(key)
        }
    }

    func passKeyDown(_ event: LoomInputEvent) {
        passedKey = event
    }

    private func keyEvent(_ press: UIPress, _ type: LoomInputEvent.EventType) -> LoomInputEvent? {
        guard let key = press.key, let code = LoomView.virtualKeyCodes[key.keyCode] else { return nil }
        return LoomInputEvent(type: type, locationInWindow: .zero, timestamp: press.timestamp, window: window, modifierFlags: LoomInputEvent.ModifierFlags(key.modifierFlags), keyCode: code, characters: key.characters, charactersIgnoringModifiers: key.charactersIgnoringModifiers)
    }

    static let virtualKeyCodes: [UIKeyboardHIDUsage: UInt16] = [
        .keyboardA: 0, .keyboardS: 1, .keyboardD: 2, .keyboardF: 3, .keyboardH: 4, .keyboardG: 5, .keyboardZ: 6, .keyboardX: 7,
        .keyboardC: 8, .keyboardV: 9, .keyboardB: 11, .keyboardQ: 12, .keyboardW: 13, .keyboardE: 14, .keyboardR: 15,
        .keyboardY: 16, .keyboardT: 17, .keyboard1: 18, .keyboard2: 19, .keyboard3: 20, .keyboard4: 21, .keyboard6: 22,
        .keyboard5: 23, .keyboardEqualSign: 24, .keyboard9: 25, .keyboard7: 26, .keyboardHyphen: 27, .keyboard8: 28,
        .keyboard0: 29, .keyboardCloseBracket: 30, .keyboardO: 31, .keyboardU: 32, .keyboardOpenBracket: 33, .keyboardI: 34,
        .keyboardP: 35, .keyboardReturnOrEnter: 36, .keyboardL: 37, .keyboardJ: 38, .keyboardQuote: 39, .keyboardK: 40,
        .keyboardSemicolon: 41, .keyboardBackslash: 42, .keyboardComma: 43, .keyboardSlash: 44, .keyboardN: 45, .keyboardM: 46,
        .keyboardPeriod: 47, .keyboardTab: 48, .keyboardSpacebar: 49, .keyboardGraveAccentAndTilde: 50,
        .keyboardDeleteOrBackspace: 51, .keyboardEscape: 53, .keypadPeriod: 65, .keypadAsterisk: 67, .keypadPlus: 69,
        .keypadNumLock: 71, .keypadSlash: 75, .keypadEnter: 76, .keypadHyphen: 78, .keypadEqualSign: 81, .keypad0: 82,
        .keypad1: 83, .keypad2: 84, .keypad3: 85, .keypad4: 86, .keypad5: 87, .keypad6: 88, .keypad7: 89, .keypad8: 91,
        .keypad9: 92, .keyboardF5: 96, .keyboardF6: 97, .keyboardF7: 98, .keyboardF3: 99, .keyboardF8: 100, .keyboardF9: 101,
        .keyboardF11: 103, .keyboardF13: 105, .keyboardF14: 107, .keyboardF10: 109, .keyboardF12: 111, .keyboardF15: 113,
        .keyboardHelp: 114, .keyboardHome: 115, .keyboardPageUp: 116, .keyboardDeleteForward: 117, .keyboardF4: 118,
        .keyboardEnd: 119, .keyboardF2: 120, .keyboardPageDown: 121, .keyboardF1: 122, .keyboardLeftArrow: 123,
        .keyboardRightArrow: 124, .keyboardDownArrow: 125, .keyboardUpArrow: 126,
    ]

    func installToggleEscape() {
        guard toggleEscape == nil, window != nil else { return }
        toggleEscape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escapeToggleDrag))
    }

    func removeToggleEscape() {
        toggleEscape = nil
    }

    public override var keyCommands: [UIKeyCommand]? {
        guard let escape = toggleEscape as? UIKeyCommand else { return super.keyCommands }
        return (super.keyCommands ?? []) + [escape]
    }

    @objc private func escapeToggleDrag() {
        cancelToggleDrag()
    }

    func forwardPress(_ event: LoomInputEvent, at p: CGPoint, into view: UIView) {
        guard let target = view.hitTest(view.convert(p, from: self), with: nil), target.canBecomeFirstResponder else { return }
        target.becomeFirstResponder()
    }

    func windowPointerHit(_ target: Element, in press: WindowPointerPress) -> (cursor: CGPoint, local: CGPoint)? {
        guard let pressWindow = press.window, window === pressWindow, !isHiddenOrHasHiddenAncestor,
              !target.style.disabled, let cursor = activeTouch?.location(in: nil) else { return nil }
        guard pressWindow.hitTest(cursor, with: nil) === self, let local = pressedHit(target, at: convert(cursor, from: nil)) else { return nil }
        return (cursor, local)
    }

    func sortSubviews(by ranks: [ObjectIdentifier: Int]) {
        let ordered = subviews.enumerated().sorted { (ranks[ObjectIdentifier($0.element)] ?? 0, $0.offset) < (ranks[ObjectIdentifier($1.element)] ?? 0, $1.offset) }
        for (index, item) in ordered.enumerated() where subviews[index] !== item.element {
            insertSubview(item.element, at: index)
        }
    }

    func makeField() -> UITextField {
        let field = UITextField()
        field.borderStyle = .none
        field.backgroundColor = nil
        field.delegate = self
        field.addTarget(self, action: #selector(fieldEdited(_:)), for: .editingChanged)
        return field
    }

    func reshapeField(_ field: LoomFieldView, multiline: Bool, id: ObjectIdentifier) -> LoomFieldView {
        let replacement: LoomFieldView = multiline ? makeEditor() : makeField()
        replacement.stringValue = field.stringValue
        if let secret = fallbackSecrets[id] {
            secret.field = replacement
        }
        if field.isFirstResponder, let parent = field.superview {
            parent.insertSubview(replacement, aboveSubview: field)
            replacement.becomeFirstResponder()
        }
        field.removeFromSuperview()
        retire(fields.updateValue(replacement, forKey: id))
        return replacement
    }

    private func makeEditor() -> LoomMultilineEditor {
        let editor = LoomMultilineEditor()
        editor.delegate = self
        editor.onSubmit = { [weak self, weak editor] in
            guard let self, let editor else { return }
            _ = self.submitField(editor)
        }
        return editor
    }

    public func textViewDidChange(_ textView: UITextView) {
        guard let editor = textView as? LoomMultilineEditor else { return }
        fieldTextChanged(editor)
    }

    func applyFieldAttributes(_ field: LoomFieldView, of e: Element, identifier: String) {
        let enabled = !e.style.disabled
        if let control = field as? UIControl, control.isEnabled != enabled {
            if !enabled, control.isFirstResponder { control.resignFirstResponder() }
            control.isEnabled = enabled
        } else if let editor = field as? UITextView, editor.isEditable != enabled {
            if !enabled, editor.isFirstResponder { editor.resignFirstResponder() }
            editor.isEditable = enabled
        }
        field.accessibilityIdentifier = identifier
        if let field = field as? UITextField, field.isSecureTextEntry != e.style.secure { field.isSecureTextEntry = e.style.secure }
    }

    @objc func fieldEdited(_ field: UITextField) {
        fieldTextChanged(field)
    }

    public func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        !submitField(textField)
    }
}
#endif
