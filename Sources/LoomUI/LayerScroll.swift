import LoomPlatform
import LoomCore

public enum LoomLayerScrolling {
    static let unboundedEdge: CGFloat = 1e8
    static let lineScroll: CGFloat = 24
    static let liveEndDelay: Double = 0.05
    static let scrollSettle: Double = 9.23

    static func scrollAnimation(duration: Double) -> CASpringAnimation {
        let w = scrollSettle / max(0.05, duration)
        let a = CASpringAnimation(keyPath: "position")
        a.mass = 1
        a.stiffness = CGFloat(w * w)
        a.damping = CGFloat(2 * w)
        a.initialVelocity = 0
        a.duration = duration
        return a
    }

}

extension Element {
    var overscrollY: CGFloat {
        let y = scrollOffset.y
        if hasEdgeExtensions { return y - clampToDeclaredEdges(y) }
        if y < 0, !edgeOpen(top: true) { return y }
        let maxY = maxScrollOffset
        return y > maxY && !edgeOpen(top: false) ? y - maxY : 0
    }
}

final class LoomLayerScrollMotion {
    final class State {
        weak var element: Element?
        var live = false
        var liveEnd: DispatchWorkItem?
        var touchDriver = LoomTouchScrollDriver()
        var touchRelease: LoomTouchReleaseDecision { touchDriver.release }
        var pointerDriver: LoomPreciseScrollSamples?
        var input: LoomScrollInputKind = .precisePointer
        init(_ e: Element) { element = e }
    }

    struct Pending {
        weak var element: Element?
        var dy: CGFloat
    }

    static let idleHold: CFTimeInterval = 0.1
    static let gestureHold: CFTimeInterval = 0.5
    static let rateHoldKey = "loom.gesture.rate"
    static let rateHoldSpan: CFTimeInterval = 1
    static var holdsGestureRate = ProcessInfo.processInfo.environment["LOOM_GESTURE_RATE"] != "0"

    private(set) weak var view: LoomView?
    private var states: [ObjectIdentifier: State] = [:]
    private var stopFrames: (() -> Void)?
    private var framesPrimed = false
    private weak var rateHold: ScrollLayer?
    private var rateHoldEnd: CFTimeInterval = 0
    private var lastDirectStep: CFTimeInterval = 0
    weak var latched: Element?
    private(set) var knobDrag: (element: Element, startY: CGFloat, startOffset: CGFloat)?
    private weak var hovered: ScrollLayer?
    var pending: Pending?
    var pendingWheelTimestamp: CFTimeInterval = 0
    var onUserScrollStep: ((Element, CGFloat, TimeInterval) -> Void)?
    var onScrollRelease: ((Element, LoomScrollReleaseReport) -> Void)?
    var legacyReleaseObserver: ((Element, LoomScrollReleaseReport) -> Void)?
    private var rejectedWheelDrag = false
    private(set) var tracking = false
    var gliding = false
    var lastInput: CFTimeInterval = 0
    let glide = LoomLayerGlide()
    var trackpad: ScrollTrackpadGestureModel?
    weak var trackpadElement: Element?
    var trackpadDirty = false
    var trackpadTimestamp: CFTimeInterval = 0
    var scheduleLiveEndWork: (Double, DispatchWorkItem) -> Void = {
        DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1)
    }

    init(view: LoomView) {
        self.view = view
    }

    deinit {
        stopFrames?()
        releaseGestureRate()
        for s in states.values { s.liveEnd?.cancel() }
    }

    var isMoving: Bool { stopFrames != nil }

    func isUserDragging(_ scroll: Element) -> Bool {
        latched === scroll && (tracking || states[ObjectIdentifier(scroll)]?.touchDriver.drag != nil)
    }

    var holdsRate: Bool { rateHold?.animation(forKey: LoomLayerScrollMotion.rateHoldKey) != nil }

    private var framesTicking: Bool { stopFrames != nil && framesPrimed }

    func state(_ e: Element) -> State {
        let id = ObjectIdentifier(e)
        if let s = states[id], s.element === e { return s }
        let s = State(e)
        states[id] = s
        return s
    }

    private func bounces(_ e: Element) -> Bool {
        guard let view else { return false }
        return view.scrollBounces && e.style.elastic != .none
    }

    func bounces(_ e: Element, top: Bool) -> Bool {
        guard !e.edgeOpen(top: top), bounces(e) else { return false }
        return top ? e.style.elastic.top : e.style.elastic.bottom
    }

    func wheel(_ event: LoomInputEvent, at p: CGPoint, scrolling target: Element?) -> Bool {
        if absorbSystemMomentum(event) { return true }
        view?.stopBudgetedLayoutPrefetch(on: event)
        let input = view?.scrollInputKind(for: event) ?? .wheel
        let gesture = event.hasPreciseScrollingDeltas && !event.phase.isEmpty && input != .wheel
        var target = target
        if !gesture, let view, view.scrollGestureShouldBegin != nil || view.scrollDefersToMultiPointerPans,
           let scroll = target ?? view.layerScrollTarget(at: p) {
            guard view.allowsWheelGesture(on: scroll, at: p, event: event, input: input) else { return false }
            target = scroll
        }
        if !gesture, glide.owned {
            let usesExtendedBounds = glide.element.map { $0.hasOpenEdges || $0.hasEdgeExtensions } ?? false
            stopGlide(touching: usesExtendedBounds, reason: "wheel")
        }
        func step() -> Bool {
            gesture ? gestureStep(event, at: p, scrolling: target, input: input) : wheelStep(event, at: p, scrolling: target)
        }
        if deferredToFrames(event) { return step() }
        var handled = false
        let clock = view?.frameClock
        let started = clock?.paces == true ? CACurrentMediaTime() : 0
        LoomFrameCommit.frame(bracket: event.scrollingDeltaY != 0) { handled = step() }
        if started > 0 { clock?.noteWork(CACurrentMediaTime() - started) }
        return handled
    }

    private func deferredToFrames(_ event: LoomInputEvent) -> Bool {
        guard let view else { return false }
        let steady = event.phase.isEmpty || event.phase == .changed || (event.phase == .began && event.hasPreciseScrollingDeltas && defersGestureStart)
        return steady && view.canDeferToFrames
    }

    private var defersGestureStart: Bool {
        LoomLayerScrollMotion.holdsGestureRate && framesTicking
    }

    private func wheelStep(_ event: LoomInputEvent, at p: CGPoint, scrolling target: Element?) -> Bool {
        guard let view else { return false }
        latched = target ?? view.layerScrollTarget(at: p)
        guard let e = latched, e.rendered else { return false }
        let dy = -(event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * LoomLayerScrolling.lineScroll)
        lastInput = CACurrentMediaTime()
        if view.canDeferToFrames {
            if let p = pending, p.element === e {
                var queued = p.dy
                if (queued < 0 && dy > 0) || (queued > 0 && dy < 0) {
                    let residual = (e.renderObject as? ScrollLayer)?.residualOffsetY() ?? 0
                    if e.hasOpenEdges || e.hasEdgeExtensions {
                        let offset = e.clampToDeclaredEdges(e.scrollOffset.y + residual)
                        queued = e.clampToDeclaredEdges(offset + queued) - offset
                    } else {
                        let maximum = e.maxScrollOffset
                        let offset = min(max(0, e.scrollOffset.y + residual), maximum)
                        queued = min(max(queued, -offset), maximum - offset)
                    }
                }
                pending?.dy = queued + dy
            } else {
                flush()
                pending = Pending(element: e, dy: dy)
            }
            if onUserScrollStep != nil { pendingWheelTimestamp = event.timestamp }
            startFrames()
            return true
        }
        flushBlended()
        if dy != 0 { scrollByWheel(dy, on: e, at: event.timestamp) }
        return true
    }

    private func gestureStep(_ event: LoomInputEvent, at p: CGPoint, scrolling target: Element?, input: LoomScrollInputKind) -> Bool {
        guard let view else { return false }
        let phase = event.phase
        let starts = phase.contains(.began) || phase.contains(.mayBegin)
        let lifted = phase.contains(.ended) || phase.contains(.cancelled)
        let candidate = starts ? target : latched ?? target
        guard let e = candidate ?? view.layerScrollTarget(at: p, bouncing: view.scrollBounces),
              e.rendered, e.frame.height > 0 else { return false }
        if starts {
            rejectedWheelDrag = !view.allowsWheelGesture(on: e, at: p, event: event, input: input)
            latched = rejectedWheelDrag ? nil : e
        }
        if rejectedWheelDrag {
            if lifted { rejectedWheelDrag = false }
            return false
        }
        if (e.renderObject as? ScrollLayer)?.programmaticScroll != nil, view.programmaticScrollYieldsToTouch(e) {
            view.cancelScrollAnimation(in: e)
        }
        let suppliedSample = suppliedDragSample(for: phase)
        let profile = view.scrollPhysicsProfile(for: e, input: input)
        if glide.owned {
            let reason = "gesture phase=\(phase.rawValue)"
            if glide.element === e, profile?.catchStop == .nextFrame {
                catchScrollGlide(reason: reason, input: input, at: suppliedSample?.time)
            } else {
                stopGlide(touching: true, reason: reason)
            }
        }
        let touchDown = phase.contains(.mayBegin) || phase.contains(.began)
        let deferredStart = phase == .began && view.canDeferToFrames && defersGestureStart
        if touchDown, !lifted { holdGestureRate(e) } else if lifted { releaseGestureRate() }
        let s = state(e)
        s.input = input
        lastInput = LoomFrameClock.now()
        if let profile {
            if let suppliedSample {
                markSuppliedDragClaimed()
                driveProfiledDrag(e, s, sample: suppliedSample, profile: profile)
                return true
            }
            if input == .precisePointer, let samplePhase = phase.scrollDragPhase {
                let eventSample = event.loomTrackpadSample
                if starts || s.pointerDriver == nil {
                    s.pointerDriver = LoomPreciseScrollSamples(startingWith: eventSample)
                } else {
                    s.pointerDriver?.receive(eventSample)
                }
                if let sample = s.pointerDriver?.sample(at: event.timestamp, phase: samplePhase) {
                    if lifted { s.pointerDriver = nil }
                    driveProfiledDrag(e, s, sample: sample, profile: profile)
                    return true
                }
            }
        }
        let sample = event.loomTrackpadSample
        if phase.contains(.mayBegin) {
            beginTrackpad(e, sample)
            if LoomLayerScrollMotion.holdsGestureRate, view.canDeferToFrames {
                tracking = true
                startFrames()
            }
            return true
        }
        if phase.contains(.began) || trackpad == nil || trackpadElement !== e {
            beginTrackpad(e, sample)
        } else {
            trackpad?.receive(sample)
        }
        if phase.contains(.began) {
            lastDirectStep = CACurrentMediaTime()
            setTracking(true, e, s)
        }
        if deferredStart || (phase == .changed && view.canDeferToFrames && !stepsDirectly(gesture: true)) {
            trackpadDirty = true
            if onUserScrollStep != nil { trackpadTimestamp = event.timestamp }
            startFrames()
            return true
        }
        synchronizeTrackpad(e, at: event.timestamp)
        if lifted {
            setTracking(false, e, s)
            releaseTrackpad(e, s, ended: !phase.contains(.cancelled), at: event.timestamp)
        }
        if tracking || gliding, view.canDeferToFrames { startFrames() }
        return true
    }

    private func stepsDirectly(gesture: Bool) -> Bool {
        guard gesture, !framesPrimed, pending == nil, !trackpadDirty, let clock = view?.frameClock else { return false }
        let native = clock.framePeriod > 0 ? clock.framePeriod / Double(max(1, clock.rateDivisor)) : 1.0 / 120
        let now = CACurrentMediaTime()
        guard now - lastDirectStep >= native * 0.75 else { return false }
        lastDirectStep = now
        return true
    }

    private var pendingStep: (element: Element, offset: CGFloat, dy: CGFloat?)? {
        if let p = pending, let e = p.element { return (e, e.scrollOffset.y, p.dy) }
        if trackpadDirty, let e = trackpadElement { return (e, e.scrollOffset.y, nil) }
        return nil
    }

    private func flushBlended() {
        let paced = pendingStep
        flush()
        if let paced { blendPacedStep(paced.element, from: paced.offset, by: paced.dy) }
    }

    func flush() {
        synchronizeDeferredTrackpad()
        guard let p = pending else { return }
        pending = nil
        guard let e = p.element, e.rendered, p.dy != 0 else { return }
        scrollByWheel(p.dy, on: e, at: pendingWheelTimestamp)
    }

    private func scrollByWheel(_ dy: CGFloat, on e: Element, at time: CFTimeInterval) {
        guard let view else { return }
        if e.overscrollY != 0 { place(e, e.clampToDeclaredEdges(e.scrollOffset.y), force: true) }
        if e.hasOpenEdges || e.hasEdgeExtensions {
            let before = e.scrollOffset.y
            let offset = e.clampToDeclaredEdges(before + dy)
            if offset != before {
                move(e, to: offset, timestamp: time)
                return
            }
        } else if onUserScrollStep != nil {
            var origin = e.scrollOffset.y
            if let layer = e.renderObject as? ScrollLayer, view.programmaticScrollYieldsToTouch(e),
               layer.hasResiduals || layer.revealFrom != nil || layer.glideTrack != nil {
                origin = min(max(0, origin + layer.residualOffsetY()), e.maxScrollOffset)
            }
            let delta = min(max(0, origin + dy), e.maxScrollOffset) - origin
            view.scrollByUser(e, by: dy)
            reportUserStep(e, delta: delta, at: time)
        } else {
            view.scrollByUser(e, by: dy)
        }
        (e.renderObject as? ScrollLayer)?.flashIndicator()
    }

    func reportUserStep(_ e: Element, delta: CGFloat, at time: TimeInterval) {
        if delta != 0 { onUserScrollStep?(e, delta, time) }
    }

    func place(_ e: Element, _ y: CGFloat, force: Bool = false) {
        guard let view else { return }
        let maxY = e.extendedEdgeOffset(top: false)
        if (y < e.extendedEdgeOffset(top: true) && !e.edgeOpen(top: true) || y > maxY && !e.edgeOpen(top: false)), !e.elasticOffsets { e.elasticOffsets = true }
        guard y != e.scrollOffset.y || force else { return }
        view.releaseHeldPositionForNavigation(e)
        e.scrollOffset.y = y
        e.sticksToBottom = y >= maxY - 0.5
        view.scrollMotionStep = true
        view.applyScroll(e)
        view.scrollMotionStep = false
    }

    func startFrames() {
        guard stopFrames == nil, let view else { return }
        framesPrimed = false
        stopFrames = view.loomScrollFrames { [weak self] dt in self?.tick(dt) }
    }

    func tick(_ dt: Double) {
        framesPrimed = true
        let active = pending != nil || trackpadDirty || glide.wantsFrame
        LoomFrameCommit.tick(active: active) { tickStep(dt) }
    }

    private func tickStep(_ dt: Double) {
        let paced = pendingStep
        let traced = LoomGlideTrace.enabled
        let began = traced ? CACurrentMediaTime() : 0
        flush()
        let flushed = traced ? CACurrentMediaTime() : 0
        var active = false
        for (id, s) in states {
            if s.element == nil {
                s.liveEnd?.cancel()
                states[id] = nil
            }
        }
        let reaped = traced ? CACurrentMediaTime() : 0
        if tickGlide() { active = true }
        let glided = traced ? CACurrentMediaTime() : 0
        if let paced { blendPacedStep(paced.element, from: paced.offset, by: paced.dy) }
        if traced, CACurrentMediaTime() - began > 0.004 {
            LoomGlideTrace.log("scroll.tick total=\(String(format: "%.2f", (CACurrentMediaTime() - began) * 1000)) flush=\(String(format: "%.2f", (flushed - began) * 1000)) glide=\(String(format: "%.2f", (glided - reaped) * 1000)) blend=\(String(format: "%.2f", (CACurrentMediaTime() - glided) * 1000))")
        }
        let hold = tracking || gliding ? LoomLayerScrollMotion.gestureHold : LoomLayerScrollMotion.idleHold
        if !active, pending == nil, !trackpadDirty, CACurrentMediaTime() - lastInput > hold {
            if let e = trackpadElement ?? latched {
                setTracking(false, e)
            } else {
                tracking = false
            }
            gliding = false
            releaseGestureRate()
            stopFrames?()
            stopFrames = nil
        } else if tracking, let e = trackpadElement, e.rendered {
            holdGestureRate(e)
        }
    }

    func holdGestureRate(_ e: Element) {
        guard LoomLayerScrollMotion.holdsGestureRate, #available(macOS 12.0, *), let view, let layer = e.renderObject as? ScrollLayer else { return }
        let now = CACurrentMediaTime()
        if rateHold === layer, now < rateHoldEnd - LoomLayerScrollMotion.rateHoldSpan / 2, layer.animation(forKey: LoomLayerScrollMotion.rateHoldKey) != nil { return }
        guard let range = LoomFrameClock.fastRange(screenRate: Float(LoomFrameClock.screenRate(of: view.window) ?? 60), lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled) else {
            releaseGestureRate()
            return
        }
        if rateHold !== layer { releaseGestureRate() }
        let a = CABasicAnimation(keyPath: "position")
        a.fromValue = NSValue(point: .zero)
        a.toValue = NSValue(point: .zero)
        a.isAdditive = true
        a.duration = LoomLayerScrollMotion.rateHoldSpan
        a.preferredFrameRateRange = range
        layer.add(a, forKey: LoomLayerScrollMotion.rateHoldKey)
        rateHold = layer
        rateHoldEnd = now + LoomLayerScrollMotion.rateHoldSpan
    }

    func releaseGestureRate() {
        guard let layer = rateHold else { return }
        rateHold = nil
        rateHoldEnd = 0
        if layer.animation(forKey: LoomLayerScrollMotion.rateHoldKey) != nil { layer.removeAnimation(forKey: LoomLayerScrollMotion.rateHoldKey) }
    }

    private func beginLive(_ s: State, _ e: Element) {
        s.liveEnd?.cancel()
        s.liveEnd = nil
        guard !s.live else { return }
        s.live = true
        view?.notifyLiveScroll(e, started: true)
    }

    func setTracking(_ tracking: Bool, _ e: Element, _ state: State? = nil) {
        let changed = self.tracking != tracking
        self.tracking = tracking
        if changed { view?.setAttachmentTracking(tracking, in: e) }
        if tracking { beginLive(state ?? self.state(e), e) }
    }

    func endLive(_ s: State, _ e: Element) {
        s.liveEnd?.cancel()
        s.liveEnd = nil
        guard s.live else { return }
        s.live = false
        view?.notifyLiveScroll(e, started: false)
    }

    func scheduleLiveEnd(_ s: State, _ e: Element) {
        guard s.live else { return }
        s.liveEnd?.cancel()
        let work = DispatchWorkItem { [weak self, weak s, weak e] in
            guard let self, let s, let e else { return }
            self.endLive(s, e)
        }
        s.liveEnd = work
        scheduleLiveEndWork(LoomLayerScrolling.liveEndDelay, work)
    }

    func reset(_ e: Element) {
        resetGlide(e)
        let state = states[ObjectIdentifier(e)]
        state?.touchDriver.reset()
        state?.pointerDriver = nil
        if pending?.element === e { pending = nil }
        if trackpadElement === e {
            trackpad = nil
            trackpadDirty = false
        }
    }

    func cancelTracking(_ e: Element) {
        reset(e)
        if latched === e || trackpadElement === e { setTracking(false, e) }
        if latched === e { latched = nil }
        if trackpadElement === e { trackpadElement = nil }
        if let s = states[ObjectIdentifier(e)] { endLive(s, e) }
    }

    private func scrollerTarget(at p: CGPoint) -> (Element, ScrollLayer, CGRect)? {
        guard let view, let e = view.layerScrollTarget(at: p), let l = e.renderObject as? ScrollLayer, l.indicatorScrollable else { return nil }
        let r = view.rect(of: e)
        guard p.x >= r.maxX - ScrollLayer.scrollerHitWidth, r.contains(p) else { return nil }
        return (e, l, r)
    }

    func hover(at p: CGPoint?) {
        guard knobDrag == nil else { return }
        let target = p.flatMap { scrollerTarget(at: $0)?.1 }
        guard hovered !== target else { return }
        hovered?.setIndicatorExpanded(false)
        target?.setIndicatorExpanded(true)
        hovered = target
    }

    func scrollerMouseDown(at p: CGPoint, modifiers: LoomInputEvent.ModifierFlags) -> Bool {
        guard let view, let (e, l, r) = scrollerTarget(at: p) else { return false }
        if hovered !== l {
            hovered?.setIndicatorExpanded(false)
            hovered = l
        }
        l.setIndicatorExpanded(true)
        let knob = l.knobRect(offset: e.scrollOffset.y, contentSize: e.contentSize).offsetBy(dx: r.minX, dy: r.minY)
        if p.y >= knob.minY && p.y <= knob.maxY {
            knobDrag = (e, p.y, e.scrollOffset.y)
            return true
        }
        if modifiers.contains(.option) {
            let h = r.height - l.scrollerInsets.top - l.scrollerInsets.bottom, travel = max(1, h - knob.height)
            let fraction = max(0, min(1, (p.y - r.minY - l.scrollerInsets.top - knob.height / 2) / travel))
            view.scroll(e, toOffset: fraction * e.maxScrollOffset, animated: false)
            knobDrag = (e, p.y, e.scrollOffset.y)
        } else {
            let page = max(1, r.height - 24)
            view.scroll(e, toOffset: e.scrollOffset.y + (p.y < knob.minY ? -page : page), animated: true)
        }
        return true
    }

    func scrollerMouseDragged(at p: CGPoint) -> Bool {
        guard let view, let drag = knobDrag else { return false }
        let e = drag.element
        guard let l = e.renderObject as? ScrollLayer else { knobDrag = nil; return false }
        let h = e.frame.height - l.scrollerInsets.top - l.scrollerInsets.bottom
        let knob = l.knobRect(offset: e.scrollOffset.y, contentSize: e.contentSize)
        let travel = max(1, h - knob.height)
        let y = drag.startOffset + (p.y - drag.startY) * e.maxScrollOffset / travel
        view.scroll(e, toOffset: y, animated: false)
        l.showIndicator()
        return true
    }

    func scrollerMouseUp(at p: CGPoint) -> Bool {
        guard let drag = knobDrag else { return false }
        knobDrag = nil
        (drag.element.renderObject as? ScrollLayer)?.flashIndicator()
        hover(at: p)
        return true
    }

    func keyDown(_ event: LoomInputEvent) -> Bool {
        guard let view, let e = view.layerScrollTarget(at: nil),
              e.maxScrollOffset > 0 || e.hasOpenEdges || e.hasEdgeExtensions else { return false }
        let page = max(1, e.frame.height - 24)
        let y = e.scrollOffset.y
        let target: CGFloat
        switch event.keyCode {
        case 116: target = y - page
        case 121: target = y + page
        case 115: target = 0
        case 119: target = e.maxScrollOffset
        case 49: target = event.modifierFlags.contains(.shift) ? y - page : y + page
        default: return false
        }
        if e.hasOpenEdges || e.hasEdgeExtensions {
            let extendedTarget = e.clampToDeclaredEdges(target)
            if extendedTarget < 0 || extendedTarget > e.maxScrollOffset {
                if glide.owned { stopGlide(touching: true, reason: "key-scroll") }
                move(e, to: extendedTarget)
                return true
            }
        }
        view.scroll(e, toOffset: target, animated: !event.isARepeat)
        (e.renderObject as? ScrollLayer)?.flashIndicator()
        return true
    }
}

extension LoomView {
    var layerScrollMotion: LoomLayerScrollMotion {
        if let m = layerScroll { return m }
        let m = LoomLayerScrollMotion(view: self)
        layerScroll = m
        return m
    }

    func layerScrollTarget(at p: CGPoint?, bouncing: Bool = false) -> Element? {
        if let p {
            if let e = hit(runtime.root, p, {
                $0.kind == .scroll && ($0.contentSize.height > $0.frame.height || $0.hasOpenEdges ||
                    $0.hasEdgeExtensions && $0.extendedEdgeOffset(top: false) > $0.extendedEdgeOffset(top: true))
            })?.0 { return e }
            guard bouncing else { return nil }
            return hit(runtime.root, p, { $0.kind == .scroll && $0.style.elastic != .none })?.0
        }
        guard let e = firstScroll(), e.rendered, !e.style.hidden else { return nil }
        return e
    }

    @discardableResult
    public func addLiveScrollObserver(_ observer: @escaping (Element, Bool) -> Void) -> Int {
        nextScrollObserver += 1
        liveScrollObservers.append((nextScrollObserver, observer))
        return nextScrollObserver
    }

    public func removeLiveScrollObserver(_ id: Int) {
        liveScrollObservers.removeAll { $0.id == id }
    }

    public func autoscroll(_ e: Element, with event: LoomInputEvent) {
        guard e.rendered, e.maxScrollOffset > 0 else { return }
        let p = convert(event.locationInWindow, from: nil)
        let r = rect(of: e)
        let dy = p.y < r.minY ? p.y - r.minY : p.y > r.maxY ? p.y - r.maxY : 0
        guard dy != 0 else { return }
        let before = e.scrollOffset.y
        scrollByUser(e, by: dy)
        if e.scrollOffset.y != before { (e.renderObject as? ScrollLayer)?.flashIndicator() }
    }

    func notifyLiveScroll(_ e: Element, started: Bool) {
        for (_, observer) in liveScrollObservers { observer(e, started) }
    }

    public func overscroll(of e: Element) -> CGFloat {
        e.overscrollY
    }
}
