#if os(iOS)
import LoomPlatform
import LoomCore

public enum LoomTouchCatchStop: Equatable {
    case presented
    case nextFrame
}

public struct LoomTouchIndirectInputPolicy: Equatable {
    public var bandCoefficient: CGFloat
    public var catchesOnScrollEvent: Bool
    public var skipsZeroForcedChange: Bool

    public init(bandCoefficient: CGFloat = 0.715, catchesOnScrollEvent: Bool = true, skipsZeroForcedChange: Bool = true) {
        self.bandCoefficient = bandCoefficient
        self.catchesOnScrollEvent = catchesOnScrollEvent
        self.skipsZeroForcedChange = skipsZeroForcedChange
    }

    var usableBandCoefficient: Double {
        bandCoefficient.isFinite && bandCoefficient > 0 ? Double(bandCoefficient) : 0.715
    }
}

public struct LoomTouchScrollConfiguration {
    public enum ReleaseDrive: Equatable {
        case layerKeyframes
        case displayLink
    }

    public enum ReleaseVelocityMapping: Equatable {
        case recognizer
        case touchMove
    }

    public var decelerationRate: UIScrollView.DecelerationRate
    public var usesScrollViewVelocityBlend: Bool
    public var releaseDrive: ReleaseDrive
    public var catchesMotionOnTouchDown: Bool
    public var usesRecognizerRelativeTranslation: Bool
    public var requestsMaximumRefreshRate: Bool
    public var shouldStopRelease: ((CGFloat) -> Bool)?
    public var indirectInput: LoomTouchIndirectInputPolicy?
    public var accumulatesFlickStreak = false
    public var releaseVelocityMapping: ReleaseVelocityMapping?
    public var integratesFlightAt120Hz = false
    public var releaseSamplesVerticalAxisOnly = false
    public var releaseProbeFrameFraction: CGFloat?
    public var catchStop: LoomTouchCatchStop = .presented

    public init(decelerationRate: UIScrollView.DecelerationRate = .normal, usesScrollViewVelocityBlend: Bool = false,
                releaseDrive: ReleaseDrive = .layerKeyframes, catchesMotionOnTouchDown: Bool = false,
                usesRecognizerRelativeTranslation: Bool = false, requestsMaximumRefreshRate: Bool = false,
                indirectInput: LoomTouchIndirectInputPolicy? = nil, shouldStopRelease: ((CGFloat) -> Bool)? = nil) {
        self.decelerationRate = decelerationRate
        self.usesScrollViewVelocityBlend = usesScrollViewVelocityBlend
        self.releaseDrive = releaseDrive
        self.catchesMotionOnTouchDown = catchesMotionOnTouchDown
        self.usesRecognizerRelativeTranslation = usesRecognizerRelativeTranslation
        self.requestsMaximumRefreshRate = requestsMaximumRefreshRate
        self.shouldStopRelease = shouldStopRelease
        self.indirectInput = indirectInput
    }

    var rate: CGFloat {
        let rate = decelerationRate.rawValue
        return (0.001...0.9999).contains(rate) ? rate : UIScrollView.DecelerationRate.normal.rawValue
    }

    var picksTouchMoveVelocity: Bool {
        releaseVelocityMapping.map { $0 == .touchMove } ?? usesScrollViewVelocityBlend
    }
}

struct LoomTouchScrollPanSample {
    let translation: CGPoint
    let velocity: CGPoint
    let time: CFTimeInterval
    var scrollViewVelocity: CGPoint?
    var recognizerTranslation: CGPoint?
    var replaysTouch = false
    var indirectInput: LoomTouchIndirectInputPolicy?
}

extension LoomLayerScrollMotion {
    func catchTouchGlide(reason: String, at time: CFTimeInterval? = nil, usingPresentation: Bool = false, replaysTouch: Bool = false) {
        guard glide.owned else { return }
        guard let view, let scroll = glide.element, let layer = (scroll.renderObject as? ScrollLayer)?.content,
              glide.plan?.touchFlight != nil, glide.continuesStepping == nil,
              view.touchScrollConfiguration?(scroll)?.catchStop == .nextFrame else {
            stopGlide(touching: true, reason: reason, at: time, usingPresentation: usingPresentation)
            return
        }
        let contact = (replaysTouch ? time : nil) ?? glide.now?() ?? CACurrentMediaTime()
        let now = layer.convertTime(contact, from: nil)
        let stop: CFTimeInterval
        if glide.now == nil, let clock = view.frameClock, clock.frameTarget > 0, clock.framePeriod > 0 {
            let target = layer.convertTime(clock.frameTarget, from: nil)
            let last = layer.convertTime(clock.frameTarget - clock.framePeriod, from: nil)
            stop = max(now, target) + max(target - last, 1.0 / 120)
        } else {
            let rate = view.scrollRefreshRateOverride ?? LoomFrameClock.screenRate(of: view.window) ?? LoomFrameClock.mainScreenRate ?? 60
            stop = now + 2 / Double(max(rate, 60))
        }
        let brakeUntil = layer.convertTime(stop, to: nil)
        stopGlide(touching: true, reason: reason, at: contact, usingPresentation: usingPresentation,
                  brakeUntil: brakeUntil.isFinite ? brakeUntil : nil)
    }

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
        let usePickedVelocity = configuration.picksTouchMoveVelocity
            && (configuration.releaseVelocityMapping == nil || phase != .ended || sample.velocity != .zero)
        var velocity = usePickedVelocity ? sample.scrollViewVelocity ?? sample.velocity : sample.velocity
        if configuration.releaseSamplesVerticalAxisOnly { velocity.x = 0 }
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
            state.touchDrag = LoomTouchScrollDrag(offset: e.scrollOffset.y, maxY: e.extendedEdgeOffset(top: false), height: e.frame.height,
                                                 minY: e.extendedEdgeOffset(top: true), minOpen: e.edgeOpen(top: true), maxOpen: e.edgeOpen(top: false),
                                                 bandCoefficient: sample.indirectInput?.usableBandCoefficient ?? ScrollRubberBandModel.touchHyperbolicCoefficient)
        }
        if phase == .mayBegin { return true }
        if phase == .began {
            if configuration.catchStop == .nextFrame { (e.renderObject as? ScrollLayer)?.dropGlide() }
            view.cancelImmediatePressForScroll()
            setTracking(true, e, state)
        }
        if phase == .began || phase == .changed {
            var streakTranslation = configuration.accumulatesFlickStreak ? sample.recognizerTranslation ?? translation : translation
            if configuration.releaseSamplesVerticalAxisOnly { streakTranslation.x = 0 }
            state.touchRelease.note(recognizerVelocity: velocity, translation: streakTranslation)
            if let y = state.touchDrag?.move(translation: translation.y, displayed: e.scrollOffset.y,
                                            maxY: e.extendedEdgeOffset(top: false), height: e.frame.height,
                                            bounceTop: bounces(e, top: true), bounceBottom: bounces(e, top: false),
                                            minY: e.extendedEdgeOffset(top: true), minOpen: e.edgeOpen(top: true), maxOpen: e.edgeOpen(top: false)) {
                move(e, to: y, timestamp: sample.time)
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
            if let onTouchRelease {
                let usedVelocity: CGFloat
                let scale: CGFloat
                if case let .decelerate(release, multiplier) = outcome {
                    usedVelocity = release.y * 1000
                    scale = multiplier
                } else {
                    usedVelocity = 0
                    scale = 1
                }
                onTouchRelease(e, LoomTouchReleaseReport(recognizerVelocity: -sample.velocity.y, usedVelocity: usedVelocity,
                                                         decelerates: outcome != .stop, vScale: scale, streak: state.touchRelease.streakCount))
            }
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
        let minY = e.extendedEdgeOffset(top: true), maxY = e.extendedEdgeOffset(top: false)
        let minOpen = e.edgeOpen(top: true), maxOpen = e.edgeOpen(top: false)
        let bounceTop = bounces(e, top: true), bounceBottom = bounces(e, top: false)
        #if DEBUG
        let signpost = LoomSignposts.begin("Loom.glide.plan", work: completed ? 1 : 0)
        #endif
        let frames = configuration.integratesFlightAt120Hz
            ? LoomGlideFrames(phase: time, period: LoomGlidePlan.replayFramePeriod, interpolates: true, releaseRelative: true)
            : glideFrames(at: time, interpolates: configuration.requestsMaximumRefreshRate)
        var plan = LoomGlidePlan(at: time, from: offset, touchVelocity: velocity, rate: rate, vScale: scale,
                                 maxY: maxY, clipHeight: e.frame.height, bounceTop: bounceTop, bounceBottom: bounceBottom,
                                 scale: layer.contentsScale, frames: frames, minOpen: minOpen, maxOpen: maxOpen, minY: minY)
        if completed, let resolveTarget = view.targetForScrollRelease {
            let projection = LoomTouchProjection.target(offset: offset, velocity: velocity, lnRate: log(rate), vScale: scale)
            let projected = e.clampToDeclaredEdges(projection)
            if let target = resolveTarget(e, velocity * 1000, projected), target.isFinite, e.rendered {
                let clamped = e.clampToDeclaredEdges(target)
                if outcome == .stop {
                    let settled = e.clampToDeclaredEdges(offset)
                    let edge: CGFloat? = offset != settled ? settled : nil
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
        if plan.touchFlight?.target == nil, configuration.releaseDrive == .layerKeyframes,
           let fraction = configuration.releaseProbeFrameFraction, fraction > 0, fraction <= 1 {
            let screenRate = view.scrollRefreshRateOverride ?? LoomFrameClock.screenRate(of: view.window) ?? LoomFrameClock.mainScreenRate ?? 60
            let lower = minOpen ? offset - LoomTouchFlight.openEdgeDistance : minY
            let upper = maxOpen ? offset + LoomTouchFlight.openEdgeDistance : maxY
            var probe = LoomTouchDeceleration(offset: offset, velocity: velocity, min: lower, max: upper,
                                              rate: rate, vScale: scale, bounceTop: bounceTop, bounceBottom: bounceBottom)
            let wasRunning = abs(velocity) >= LoomTouchDeceleration.velocityFloor || offset < lower || offset > upper
            let result = probe.step(dtMs: 1000 * fraction / CGFloat(max(screenRate, 60)))
            if result.endedDeceleration && wasRunning { state.touchRelease.resetStreakAfterDeceleration() }
            if result.settled && probe.stopArrival == nil {
                move(e, to: probe.offset)
                scheduleLiveEnd(state, e)
                return
            }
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
        replayTouchScroll(in: scroll, phase: phase, translation: translation, timestamp: timestamp, velocity: velocity, indirect: false)
    }

    func replayTouchScroll(in scroll: Element, phase: LoomInputEvent.Phase, translation: CGPoint,
                           timestamp: CFTimeInterval, velocity: CGPoint, indirect: Bool, touchMoveVelocity: CGPoint? = nil) -> Bool {
        guard Thread.isMainThread, scroll.kind == .scroll, scroll.rendered, renderer.scrolls[ObjectIdentifier(scroll)] === scroll,
              timestamp.isFinite,
              translation.x.isFinite, translation.y.isFinite, velocity.x.isFinite, velocity.y.isFinite,
              let configuration = touchScrollConfiguration?(scroll) else { return false }
        let motion = layerScrollMotion
        switch phase {
        case .mayBegin:
            if configuration.accumulatesFlickStreak { motion.beginTouchTracking(scroll, at: timestamp) }
            motion.catchTouchGlide(reason: "touch-replay contact", at: timestamp, replaysTouch: true)
            touchScrollHysteresis = .zero
        case .began:
            motion.catchTouchGlide(reason: "touch-replay began", at: timestamp, replaysTouch: true)
            touchScrollHysteresis = CGPoint(x: copysign(min(abs(translation.x), 10), translation.x),
                                            y: copysign(min(abs(translation.y), 10), translation.y))
        case .changed, .ended, .cancelled:
            guard motion.latched === scroll, motion.state(scroll).touchDrag != nil else { return false }
        default:
            return false
        }
        let travel = CGPoint(x: translation.x - touchScrollHysteresis.x, y: translation.y - touchScrollHysteresis.y)
        let sample = LoomTouchScrollPanSample(translation: travel, velocity: velocity, time: timestamp,
                                             scrollViewVelocity: touchMoveVelocity,
                                             recognizerTranslation: configuration.usesRecognizerRelativeTranslation || configuration.accumulatesFlickStreak ? translation : nil,
                                             replaysTouch: true, indirectInput: indirect ? configuration.indirectInput : nil)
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
