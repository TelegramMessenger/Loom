import LoomPlatform
import LoomCore

extension LoomLayerScrollMotion {
    func absorbSystemMomentum(_ event: LoomInputEvent) -> Bool {
        let momentum = event.momentumPhase
        guard event.phase.isEmpty, !momentum.isEmpty else { return false }
        if glide.plan?.touchFlight != nil { return true }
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
        let outOfBounds = e.overscrollY != 0
        if seed != 0 || outOfBounds || ended, startPhysicsGlide(e, velocity: seed, completedRelease: ended) { return }
        if outOfBounds { place(e, e.clampToDeclaredEdges(e.scrollOffset.y), force: true) }
        scheduleLiveEnd(s, e)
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
}
