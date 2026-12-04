#if os(iOS)
import LoomPlatform
import LoomCore

public struct LoomTouchScrollConfiguration {
    public enum ReleaseDrive: Equatable {
        case layerKeyframes
        case displayLink
    }

    public var decelerationRate: UIScrollView.DecelerationRate
    public var usesScrollViewVelocityBlend: Bool
    public var releaseDrive: ReleaseDrive
    public var catchesMotionOnTouchDown: Bool
    public var usesRecognizerRelativeTranslation: Bool
    public var requestsMaximumRefreshRate: Bool
    public var shouldStopRelease: ((CGFloat) -> Bool)?

    public init(decelerationRate: UIScrollView.DecelerationRate = .normal, usesScrollViewVelocityBlend: Bool = false,
                releaseDrive: ReleaseDrive = .layerKeyframes, catchesMotionOnTouchDown: Bool = false,
                usesRecognizerRelativeTranslation: Bool = false, requestsMaximumRefreshRate: Bool = false,
                shouldStopRelease: ((CGFloat) -> Bool)? = nil) {
        self.decelerationRate = decelerationRate
        self.usesScrollViewVelocityBlend = usesScrollViewVelocityBlend
        self.releaseDrive = releaseDrive
        self.catchesMotionOnTouchDown = catchesMotionOnTouchDown
        self.usesRecognizerRelativeTranslation = usesRecognizerRelativeTranslation
        self.requestsMaximumRefreshRate = requestsMaximumRefreshRate
        self.shouldStopRelease = shouldStopRelease
    }

    var rate: CGFloat {
        let rate = decelerationRate.rawValue
        return (0.001...0.9999).contains(rate) ? rate : UIScrollView.DecelerationRate.normal.rawValue
    }
}

struct LoomTouchScrollPanSample {
    let translation: CGPoint
    let velocity: CGPoint
    let time: CFTimeInterval
    var scrollViewVelocity: CGPoint?
    var recognizerTranslation: CGPoint?
    var replaysTouch = false
}

extension LoomLayerScrollMotion {
    func beginTouchTracking(_ e: Element, at time: CFTimeInterval) {
        let state = state(e)
        state.touchRelease.beginTouchTracking(at: time)
        state.touchTrackingBegan = true
    }

    func endTouchTracking(_ e: Element) {
        state(e).touchTrackingBegan = false
    }

    func resetTouchTracking(_ state: State?) {
        state?.touchTrackingBegan = false
        state?.touchDrag = nil
        state?.touchRelease.resetStreakAfterDeceleration()
    }

    func noteTouchGlideProgress(_ e: Element, plan: LoomGlidePlan, at time: CFTimeInterval) {
        if plan.touchFlight != nil, plan.isBouncing(at: time) || time >= plan.finish {
            state(e).touchRelease.resetStreakAfterDeceleration()
        }
    }

    func refreshTouchGlideEdges(_ e: Element, at time: CFTimeInterval) {
        guard let plan = glide.plan, plan.touchFlight != nil else { return }
        let top = bounces(e, top: true), bottom = bounces(e, top: false)
        #if DEBUG
        let signpost = top != plan.bounceTop || bottom != plan.bounceBottom
            ? LoomSignposts.begin("Loom.glide.plan.retarget", count: plan.touchFlight?.samples.count ?? 0) : nil
        #endif
        let refreshed = plan.replacingTouchEdges(at: time, top: top, bottom: bottom)
        #if DEBUG
        signpost?.end(count: refreshed?.touchFlight?.samples.count ?? 0)
        #endif
        guard let refreshed else { return }
        glide.plan = refreshed
        glide.noteRetarget()
        glide.issued = false
        glide.reason = "touch-edge"
    }

    func touchGestureStep(_ e: Element, _ state: State, phase: LoomInputEvent.Phase) -> Bool {
        guard let view, let currentSample = view.touchScrollPanSample,
              let configuration = view.touchScrollConfiguration?(e) else { return false }
        let sample = phase == .began ? view.touchScrollPanStart ?? currentSample : currentSample
        let translation = configuration.usesRecognizerRelativeTranslation ? sample.recognizerTranslation ?? sample.translation : sample.translation
        let velocity = configuration.usesScrollViewVelocityBlend ? sample.scrollViewVelocity ?? sample.velocity : sample.velocity
        view.touchScrollPanOwnsScroll = true
        if phase == .mayBegin || phase == .began || state.touchDrag == nil {
            latched = e
            trackpad = nil
            trackpadElement = nil
            trackpadDirty = false
            if let layer = e.renderObject as? ScrollLayer, layer.hasResiduals || layer.revealFrom != nil {
                view.scrollByUser(e, by: 0, maximumRate: configuration.requestsMaximumRefreshRate ? view.maximumScrollRefreshRate : nil)
            }
            if !state.touchTrackingBegan {
                beginTouchTracking(e, at: sample.time)
            }
            state.touchRelease.beginGesture()
            state.touchDrag = LoomTouchScrollDrag(offset: e.scrollOffset.y, maxY: e.maxScrollOffset, height: e.frame.height)
        }
        if phase == .mayBegin { return true }
        if phase == .began {
            view.cancelImmediatePressForScroll()
            setTracking(true, e, state)
        }
        if phase == .began || phase == .changed {
            state.touchRelease.note(recognizerVelocity: velocity, translation: translation)
            if let y = state.touchDrag?.move(translation: translation.y, displayed: e.scrollOffset.y,
                                            maxY: e.maxScrollOffset, height: e.frame.height,
                                            bounceTop: bounces(e, top: true), bounceBottom: bounces(e, top: false)) {
                move(e, to: y)
            }
        }
        if phase == .ended || phase == .cancelled {
            let completed = phase == .ended
            let stop = completed && configuration.shouldStopRelease?(-velocity.y) == true
            let outcome = completed ? state.touchRelease.release(recognizerVelocity: stop ? .zero : velocity, at: sample.time) : .stop
            if !completed { state.touchRelease.resetStreakAfterDeceleration() }
            endTouchTracking(e)
            state.touchDrag = nil
            setTracking(false, e, state)
            releaseTouch(e, state, configuration: configuration, outcome: outcome, completed: completed,
                         replayTime: sample.replaysTouch ? sample.time : nil)
        }
        return true
    }

    private func releaseTouch(_ e: Element, _ state: State, configuration: LoomTouchScrollConfiguration,
                              outcome: LoomTouchReleaseDecision.Outcome, completed: Bool, replayTime: CFTimeInterval?) {
        guard let view, let layer = e.renderObject as? ScrollLayer, !layer.horizontal else {
            scheduleLiveEnd(state, e)
            return
        }
        let velocity: CGFloat
        let scale: CGFloat
        switch outcome {
        case let .decelerate(release, vScale):
            velocity = release.y
            scale = vScale
        case .stop:
            velocity = 0
            scale = 1
        }
        let time = replayTime ?? glide.now?() ?? CACurrentMediaTime()
        let rate = configuration.rate
        let maximumRate = configuration.requestsMaximumRefreshRate ? view.maximumScrollRefreshRate : nil
        let offset = e.scrollOffset.y
        #if DEBUG
        let signpost = LoomSignposts.begin("Loom.glide.plan", work: completed ? 1 : 0)
        #endif
        var plan = LoomGlidePlan(at: time, from: offset, touchVelocity: velocity, rate: rate, vScale: scale,
                                 maxY: e.maxScrollOffset, clipHeight: e.frame.height, bounceTop: bounces(e, top: true),
                                 bounceBottom: bounces(e, top: false), scale: layer.contentsScale,
                                 frames: glideFrames(at: time, interpolates: configuration.requestsMaximumRefreshRate))
        if completed, let resolveTarget = view.targetForScrollRelease {
            let projection = LoomTouchProjection.target(offset: offset, velocity: velocity, lnRate: log(rate), vScale: scale)
            let projected = min(max(0, projection), e.maxScrollOffset)
            if let target = resolveTarget(e, velocity * 1000, projected), target.isFinite, e.rendered {
                let clamped = min(max(0, target), e.maxScrollOffset)
                if outcome == .stop {
                    let edge: CGFloat? = offset < 0 ? 0 : offset > e.maxScrollOffset ? e.maxScrollOffset : nil
                    let interiorRetarget = target == clamped && clamped != edge
                    if edge == nil || interiorRetarget {
                        plan = plan.settling(at: clamped, animatedTouchScroll: true)
                    }
                } else if abs(clamped - projected) > 0.5 {
                    plan = plan.settling(at: clamped)
                }
            }
        }
        #if DEBUG
        signpost?.end(count: 1, work: plan.touchFlight?.samples.count ?? 0)
        #endif
        if !e.rendered || e.renderObject as? ScrollLayer !== layer {
            scheduleLiveEnd(state, e)
            return
        }
        let continuesStepping: (() -> Bool)? = configuration.releaseDrive == .displayLink ? { [weak view, weak e] in
            guard let view, let e else { return false }
            return view.touchScrollConfiguration?(e)?.releaseDrive == .displayLink
        } : nil
        if !startGlide(plan, for: e, on: layer, continuesStepping: continuesStepping, maximumRefreshRate: maximumRate) {
            move(e, to: plan.rest)
            state.touchRelease.resetStreakAfterDeceleration()
            scheduleLiveEnd(state, e)
        }
    }

    func releaseTargetPlan(_ e: Element, _ layer: ScrollLayer, at time: CFTimeInterval, from offset: CGFloat, seed: CGFloat) -> LoomGlidePlan? {
        guard let view, let resolveTarget = view.targetForScrollRelease else { return nil }
        let velocity = view.touchScrollReleaseVelocityY.flatMap { $0.isFinite ? $0 : nil } ?? seed
        let projected = glidePlan(e, layer, at: time, from: offset, velocity: velocity)
        guard let target = resolveTarget(e, velocity, projected.rest), target.isFinite else { return nil }
        return projected.settling(at: target)
    }
}

extension LoomView {
    public func isDisplayLinkDrivenScrollRelease(in scroll: Element) -> Bool {
        guard let glide = layerScroll?.glide, glide.owned, glide.element === scroll else { return false }
        return glide.continuesStepping != nil
    }

    @_spi(LoomBench) @discardableResult
    public func replayTouchScroll(in scroll: Element, phase: LoomInputEvent.Phase, translation: CGPoint,
                                  timestamp: CFTimeInterval, velocity: CGPoint) -> Bool {
        guard Thread.isMainThread, scroll.kind == .scroll, scroll.rendered, renderer.scrolls[ObjectIdentifier(scroll)] === scroll,
              timestamp.isFinite,
              translation.x.isFinite, translation.y.isFinite, velocity.x.isFinite, velocity.y.isFinite,
              let configuration = touchScrollConfiguration?(scroll) else { return false }
        let motion = layerScrollMotion
        switch phase {
        case .mayBegin:
            motion.stopGlide(touching: true, reason: "touch-replay contact", at: timestamp)
            touchScrollHysteresis = .zero
        case .began:
            motion.stopGlide(touching: true, reason: "touch-replay began", at: timestamp)
            touchScrollHysteresis = CGPoint(x: copysign(min(abs(translation.x), 10), translation.x),
                                            y: copysign(min(abs(translation.y), 10), translation.y))
        case .changed, .ended, .cancelled:
            guard motion.latched === scroll, motion.state(scroll).touchDrag != nil else { return false }
        default:
            return false
        }
        let travel = CGPoint(x: translation.x - touchScrollHysteresis.x, y: translation.y - touchScrollHysteresis.y)
        let sample = LoomTouchScrollPanSample(translation: travel, velocity: velocity, time: timestamp,
                                             recognizerTranslation: configuration.usesRecognizerRelativeTranslation ? translation : nil,
                                             replaysTouch: true)
        touchScrollPanSample = sample
        if phase == .began { touchScrollPanStart = sample }
        defer {
            touchScrollPanSample = nil
            touchScrollPanOwnsScroll = false
            if phase == .ended || phase == .cancelled { touchScrollPanStart = nil }
        }
        let event = LoomInputEvent(type: .scrollWheel, locationInWindow: .zero, timestamp: timestamp, window: window, phase: phase)
        return motion.wheel(event, at: .zero, scrolling: scroll)
    }
}

extension LoomInputEvent {
    var loomTrackpadSample: ScrollGestureVelocityModel.Event {
        ScrollGestureVelocityModel.Event(
            acceleratedDeltaX: Double(scrollingDeltaX),
            acceleratedDeltaY: Double(scrollingDeltaY),
            timestamp: timestamp,
            phase: ScrollGestureVelocityModel.Phase(rawValue: phase.rawValue),
            momentumPhase: ScrollGestureVelocityModel.Phase(rawValue: momentumPhase.rawValue)
        )
    }
}
#endif
