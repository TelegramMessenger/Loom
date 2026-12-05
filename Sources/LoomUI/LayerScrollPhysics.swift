import LoomPlatform
import LoomCore

extension LoomLayerScrollMotion {
    func absorbSystemMomentum(_ event: LoomInputEvent) -> Bool {
        let momentum = event.momentumPhase
        guard event.phase.isEmpty, !momentum.isEmpty else { return false }
        if glide.plan?.touchFlight != nil { return true }
        if momentum.contains(.began), tracking, let e = latched ?? trackpadElement, e.rendered,
           let profile = view?.scrollPhysicsProfile(for: e, input: .precisePointer) {
            let state = state(e)
            if state.input == .precisePointer, let sample = state.pointerDriver?.sample(at: event.timestamp, phase: .ended) {
                state.pointerDriver = nil
                driveProfiledDrag(e, state, sample: sample, profile: profile)
                return true
            }
        }
        if LoomLayerScrolling.logsMomentum {
            NSLog("loom.momentum t=%.5f dy=%.3f momentum=%lu glide=%d", event.timestamp, Double(-event.scrollingDeltaY), momentum.rawValue, glide.owned ? 1 : 0)
        }
        guard glide.owned, trackpad != nil else { return true }
        trackpad?.receive(event.loomTrackpadSample)
        guard momentum.contains(.ended) || momentum.contains(.cancelled), let e = glide.element, let model = trackpad else { return true }
        var shown = e.scrollOffset.y
        if let layer = e.renderObject as? ScrollLayer, let track = layer.glideTrack {
            shown = track.offset(at: layer.content.convertTime(glide.now?() ?? CACurrentMediaTime(), from: nil))
        }
        if model.systemMomentumEndFreezesGlide(atShownOrigin: Double(shown)) {
            stopGlide(touching: true, reason: "system-momentum-end")
        }
        return true
    }

    func trackpadGeometry(_ e: Element) -> ScrollRubberBandModel.Geometry {
        let far = Double(LoomLayerScrolling.unboundedEdge)
        let minY = Double(e.extendedEdgeOffset(top: true))
        let maxY = Double(e.extendedEdgeOffset(top: false))
        return ScrollRubberBandModel.Geometry(
            minimumOffset: e.edgeOpen(top: true) ? Double(e.scrollOffset.y - LoomTouchFlight.openEdgeDistance) : bounces(e, top: true) ? minY : minY - far,
            maximumOffset: e.edgeOpen(top: false) ? Double(e.scrollOffset.y + LoomTouchFlight.openEdgeDistance) : bounces(e, top: false) ? maxY : maxY + far,
            clipHeight: Double(e.frame.height)
        )
    }

    func beginTrackpad(_ e: Element, _ sample: ScrollGestureVelocityModel.Event) {
        let scale = max(1, (e.renderObject as? CALayer)?.contentsScale ?? 2)
        trackpad = ScrollTrackpadGestureModel(
            origin: Double(e.scrollOffset.y),
            geometry: trackpadGeometry(e),
            initialDeltaX: sample.unacceleratedDeltaX,
            initialDeltaY: sample.unacceleratedDeltaY,
            timestamp: sample.timestamp,
            pointsPerPixel: Double(1 / scale)
        )
        trackpadElement = e
    }

    func synchronizeDeferredTrackpad() {
        guard trackpadDirty else { return }
        trackpadDirty = false
        guard let e = trackpadElement, e.rendered else { return }
        synchronizeTrackpad(e, at: trackpadTimestamp)
    }

    private func alignTrackpad(with e: Element) {
        trackpad?.geometry = trackpadGeometry(e)
        let shown = Double(e.scrollOffset.y)
        if let origin = trackpad?.canonicalOrigin, abs(origin - shown) > 1e-6 {
            trackpad?.moveCanonicalOrigin(to: shown)
        }
    }

    private func clampedToStiffEdges(_ e: Element, _ y: CGFloat) -> CGFloat {
        let lower: CGFloat = e.edgeOpen(top: true) || bounces(e, top: true) ? -.infinity : e.extendedEdgeOffset(top: true)
        let upper: CGFloat = e.edgeOpen(top: false) || bounces(e, top: false) ? .infinity : e.extendedEdgeOffset(top: false)
        return min(max(y, lower), upper)
    }

    func synchronizeTrackpad(_ e: Element, at time: CFTimeInterval = 0) {
        trackpadDirty = false
        guard trackpad != nil else { return }
        alignTrackpad(with: e)
        guard let tick = trackpad?.synchronize() else { return }
        let origin = CGFloat(tick.canonicalOrigin)
        let clamped = clampedToStiffEdges(e, origin)
        if clamped != origin { trackpad?.moveCanonicalOrigin(to: Double(clamped)) }
        move(e, to: clamped, timestamp: time)
    }

    func move(_ e: Element, to y: CGFloat, timestamp: CFTimeInterval? = nil) {
        guard let view else { return }
        let before = e.scrollOffset.y
        guard y != before else { return }
        let maxY = e.maxScrollOffset
        if e.hasOpenEdges || e.hasEdgeExtensions {
            view.cancelPendingMinimalReveal()
            if (e.renderObject as? ScrollLayer)?.programmaticScroll != nil, view.programmaticScrollYieldsToTouch(e) {
                view.cancelScrollAnimation(in: e)
            }
            place(e, y)
            e.retireEdgeSlack()
        } else if before >= 0, before <= maxY, y >= 0, y <= maxY {
            view.scrollByUser(e, by: y - before)
        } else {
            place(e, y)
        }
        if let timestamp, onUserScrollStep != nil { reportUserStep(e, delta: y - before, at: timestamp) }
        (e.renderObject as? ScrollLayer)?.flashIndicator()
    }

    func releaseTrackpad(_ e: Element, _ s: State, ended: Bool, at time: CFTimeInterval) {
        guard trackpad != nil else {
            scheduleLiveEnd(s, e)
            return
        }
        alignTrackpad(with: e)
        guard let lift = trackpad?.lift() else { return }
        move(e, to: clampedToStiffEdges(e, CGFloat(lift.origin)), timestamp: time)
        let seed = CGFloat(lift.velocity)
        let inputVelocity = onScrollRelease.map { _ in CGFloat(-(trackpad?.monitor.velocityY ?? 0)) }
        let outOfBounds = e.overscrollY != 0
        let started = (seed != 0 || outOfBounds || ended) && startPhysicsGlide(e, velocity: seed, completedRelease: ended)
        if ended, let onScrollRelease, let inputVelocity {
            onScrollRelease(e, LoomScrollReleaseReport(input: s.input, inputVelocity: inputVelocity, usedVelocity: started ? seed : 0,
                                                      decelerates: started && seed != 0, velocityScale: 1, streak: 0))
        }
        if started { return }
        if outOfBounds { place(e, e.clampToDeclaredEdges(e.scrollOffset.y), force: true) }
        scheduleLiveEnd(s, e)
    }

    private func releaseTargetPlan(_ e: Element, _ layer: ScrollLayer, at time: TimeInterval, from offset: CGFloat, seed: CGFloat) -> LoomGlidePlan? {
        guard let view, let resolveTarget = view.targetForScrollRelease else { return nil }
        let velocity = view.backendReleaseVelocity ?? seed
        let projected = glidePlan(e, layer, at: time, from: offset, velocity: velocity)
        guard let target = resolveTarget(e, velocity, projected.rest), target.isFinite else { return nil }
        return projected.settling(at: target)
    }

    @discardableResult
    func startPhysicsGlide(_ e: Element, velocity v: CGFloat, completedRelease: Bool = false) -> Bool {
        guard view != nil, e.rendered, let layer = e.renderObject as? ScrollLayer, !layer.horizontal else { return false }
        #if DEBUG
        let signpost = LoomSignposts.begin("Loom.glide.plan", work: completedRelease ? 1 : 0)
        #endif
        let targetPlan = completedRelease ? releaseTargetPlan(e, layer, at: glide.now?() ?? CACurrentMediaTime(), from: e.scrollOffset.y, seed: v) : nil
        guard targetPlan != nil || v != 0 || e.overscrollY != 0 else {
            #if DEBUG
            signpost?.end()
            #endif
            return false
        }
        if glide.owned { stopGlide(touching: true, reason: "release") }
        let t = targetPlan?.anchorTime ?? glide.now?() ?? CACurrentMediaTime()
        let model = e.scrollOffset.y
        let plan = targetPlan ?? glidePlan(e, layer, at: t, from: model, velocity: v)
        #if DEBUG
        signpost?.end(count: 1, work: plan.touchFlight?.samples.count ?? 0)
        #endif
        return startGlide(plan, for: e, on: layer)
    }

    @discardableResult
    func startGlide(_ plan: LoomGlidePlan, for e: Element, on layer: ScrollLayer, continuesStepping: (() -> Bool)? = nil,
                    maximumRefreshRate: Float? = nil) -> Bool {
        guard let view, plan.finish > plan.anchorTime else { return false }
        let t = plan.anchorTime
        let model = e.scrollOffset.y
        glide.release()
        glide.element = e
        glide.owned = true
        glide.projectsLazyRows = view.runtime.lazyForEaches.contains { view.verticalListTop($0)?.scroll === e }
        glide.reachFraction = glide.projectsLazyRows ? LoomLayerScrolling.glideRampStart : 1
        reportGlidePath(of: layer, e)
        glide.lastModel = model
        glide.lastMaxY = e.maxScrollOffset
        glide.lastEdgeBounds = e.hasEdgeExtensions ? (e.extendedEdgeOffset(top: true), e.extendedEdgeOffset(top: false)) : nil
        glide.issued = false
        glide.plan = plan
        glide.pendingPlanKind = .release
        glide.continuesStepping = continuesStepping
        glide.maximumRefreshRate = maximumRefreshRate
        syncTouchReleaseFrameRate()
        if continuesStepping != nil {
            layer.dropTrackingBlend()
            layer.dropGlide()
        }
        glide.reason = "release"
        LoomTraceClock.glideActive = true
        gliding = true
        lastInput = CACurrentMediaTime()
        if LoomGlideTrace.enabled {
            LoomGlideTrace.log("physics v=\(String(format: "%.1f", plan.initialVelocity)) model=\(LoomGlideTrace.f(model)) rest=\(LoomGlideTrace.f(plan.rest)) bounce=\(plan.bounceTime.map { String(format: "%.3f", $0 - t) } ?? "-") finish=\(String(format: "%.3f", plan.finish - t))")
        }
        LoomFrameCommit.frame(bracket: true) { _ = tickGlide() }
        startFrames()
        return true
    }

    func beginTouchTracking(_ e: Element, at time: TimeInterval) {
        state(e).touchDriver.contact(at: time)
    }

    func endTouchTracking(_ e: Element) {
        state(e).touchDriver.endContact()
    }

    func catchScrollGlide(reason: String, input: LoomScrollInputKind, at time: TimeInterval? = nil,
                          usingPresentation: Bool = false, usesSampleTime: Bool = false) {
        guard glide.owned else { return }
        guard let view, let scroll = glide.element, let layer = (scroll.renderObject as? ScrollLayer)?.content,
              glide.continuesStepping == nil, let profile = view.scrollPhysicsProfile(for: scroll, input: input),
              profile.catchStop == .nextFrame, profile.catchFlight == .anyBackendTrack || glide.plan?.touchFlight != nil else {
            stopGlide(touching: true, reason: reason, at: time, usingPresentation: usingPresentation)
            return
        }
        let contact = (usesSampleTime ? time : nil) ?? glide.now?() ?? LoomFrameClock.now()
        let now = layer.convertTime(contact, from: nil)
        var target: TimeInterval?
        var period: TimeInterval?
        if glide.now == nil, let clock = view.frameClock, clock.frameTarget > 0, clock.framePeriod > 0 {
            let localTarget = layer.convertTime(clock.frameTarget, from: nil)
            target = localTarget
            period = localTarget - layer.convertTime(clock.frameTarget - clock.framePeriod, from: nil)
        }
        let stop = LoomTouchScrollDriver.brakeTime(now: now, target: target, period: period, displayRate: view.scrollDisplayRate)
        let brakeUntil = layer.convertTime(stop, to: nil)
        stopGlide(touching: true, reason: reason, at: contact, usingPresentation: usingPresentation,
                  brakeUntil: brakeUntil.isFinite ? brakeUntil : nil)
    }

    private func dragEdges(_ e: Element) -> LoomTouchScrollDriver.Edges {
        .init(offset: e.scrollOffset.y, min: e.extendedEdgeOffset(top: true), max: e.extendedEdgeOffset(top: false),
              height: e.frame.height, minOpen: e.edgeOpen(top: true), maxOpen: e.edgeOpen(top: false),
              bounceTop: bounces(e, top: true), bounceBottom: bounces(e, top: false))
    }

    func driveProfiledDrag(_ e: Element, _ state: State, sample: LoomScrollDragSample, profile: LoomScrollPhysicsProfile) {
        guard let view else { return }
        let phase = sample.phase
        if phase == .contact || phase == .began || state.touchDriver.drag == nil {
            latched = e
            trackpad = nil
            trackpadElement = nil
            trackpadDirty = false
            if let layer = e.renderObject as? ScrollLayer, layer.hasResiduals || layer.revealFrom != nil {
                view.scrollByUser(e, by: 0, maximumRate: profile.prefersMaximumRefreshRate ? view.backendMaximumScrollRate : nil)
            }
            state.touchDriver.begin(sample, edges: dragEdges(e), profile: profile)
        }
        if phase == .began {
            if profile.catchStop == .nextFrame { (e.renderObject as? ScrollLayer)?.dropGlide() }
            view.cancelScrollDragPress()
            setTracking(true, e, state)
        }
        if phase == .began || phase == .changed,
           let offset = state.touchDriver.move(sample, edges: dragEdges(e), profile: profile) {
            move(e, to: offset, timestamp: sample.time)
        }
        if phase == .ended || phase == .cancelled {
            let outcome = state.touchDriver.lift(sample, profile: profile)
            setTracking(false, e, state)
            if onScrollRelease != nil || legacyReleaseObserver != nil {
                let report = LoomScrollReleaseReport(input: sample.input, inputVelocity: -sample.velocity.y,
                                                     usedVelocity: outcome.velocityY * 1000, decelerates: outcome != .stop,
                                                     velocityScale: outcome.velocityScale, streak: state.touchDriver.release.streakCount)
                onScrollRelease?(e, report)
                legacyReleaseObserver?(e, report)
            }
            releaseProfiledDrag(e, state, profile: profile, input: sample.input, outcome: outcome,
                                completed: phase == .ended, replayTime: sample.usesSampleTime ? sample.time : nil)
        }
    }

    func noteTouchGlideProgress(_ e: Element, plan: LoomGlidePlan, at time: CFTimeInterval) {
        if plan.touchFlight != nil, plan.isBouncing(at: time) || time >= plan.finish {
            state(e).touchDriver.resetStreak()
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

    private func releaseProfiledDrag(_ e: Element, _ state: State, profile: LoomScrollPhysicsProfile, input: LoomScrollInputKind,
                              outcome: LoomTouchReleaseDecision.Outcome, completed: Bool, replayTime: CFTimeInterval?) {
        guard let view, let layer = e.renderObject as? ScrollLayer, !layer.horizontal else {
            scheduleLiveEnd(state, e)
            return
        }
        let velocity = outcome.velocityY
        let scale = outcome.velocityScale
        let time = replayTime ?? glide.now?() ?? CACurrentMediaTime()
        let rate = profile.rate
        let maximumRate = profile.prefersMaximumRefreshRate ? view.backendMaximumScrollRate : nil
        let offset = e.scrollOffset.y
        let minY = e.extendedEdgeOffset(top: true), maxY = e.extendedEdgeOffset(top: false)
        let minOpen = e.edgeOpen(top: true), maxOpen = e.edgeOpen(top: false)
        let bounceTop = bounces(e, top: true), bounceBottom = bounces(e, top: false)
        #if DEBUG
        let signpost = LoomSignposts.begin("Loom.glide.plan", work: completed ? 1 : 0)
        #endif
        let frames = profiledFlightFrames(at: time, profile: profile, view: view)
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
        if plan.touchFlight?.target == nil,
           let offset = state.touchDriver.probe(edges: dragEdges(e), velocity: velocity, scale: scale,
                                                profile: profile, displayRate: view.scrollDisplayRate) {
            move(e, to: offset)
            scheduleLiveEnd(state, e)
            return
        }
        let continuesStepping: (() -> Bool)? = profile.releaseDrive == .perFrame ? { [weak view, weak e] in
            guard let view, let e else { return false }
            return view.scrollPhysicsProfile(for: e, input: input)?.releaseDrive == .perFrame
        } : nil
        if !startGlide(plan, for: e, on: layer, continuesStepping: continuesStepping, maximumRefreshRate: maximumRate) {
            move(e, to: plan.rest)
            state.touchDriver.resetStreak()
            scheduleLiveEnd(state, e)
        }
    }

    private func profiledFlightFrames(at time: TimeInterval, profile: LoomScrollPhysicsProfile, view: LoomView) -> LoomGlideFrames {
        if let period = profile.samplePeriod {
            return LoomGlideFrames(phase: time, period: period, interpolates: true, releaseRelative: true)
        }
        if glide.now != nil, let period = profile.replaySamplePeriod {
            return LoomGlideFrames(phase: time, period: period)
        }
        let target = view.frameClock?.frameTarget ?? 0
        let phase = profile.flightFramePhase == .displayTarget && glide.now == nil && target > 0 ? target : time
        let rate: Double
        switch profile.flightFrameCadence {
        case .interpolated(let rate) where (1...1000).contains(rate):
            return LoomGlideFrames(phase: phase, period: 1 / rate, interpolates: true)
        case .nativeDisplay:
            rate = Double(LoomFrameClock.screenRate(of: view.window) ?? LoomFrameClock.mainScreenRate ?? 60)
        default:
            rate = Double(view.scrollDisplayRate)
        }
        return LoomGlideFrames(phase: phase, period: 1 / max(1, rate))
    }
}

extension LoomInputEvent.Phase {
    var scrollDragPhase: LoomScrollDragSample.Phase? {
        if contains(.cancelled) { return .cancelled }
        if contains(.ended) { return .ended }
        if contains(.began) { return .began }
        if contains(.mayBegin) { return .contact }
        if contains(.changed) { return .changed }
        return nil
    }
}
