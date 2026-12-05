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

    public func physicsProfile(for input: LoomScrollInputKind = .touch) -> LoomScrollPhysicsProfile? {
        guard input == .touch || input == .precisePointer && indirectInput != nil else { return nil }
        var profile = LoomScrollPhysicsProfile()
        profile.decelerationRate = Double(decelerationRate.rawValue)
        if input == .precisePointer, let indirectInput {
            profile.bandCoefficient = indirectInput.usableBandCoefficient
            profile.indirectCatch = .init(catchesOnScrollEvent: indirectInput.catchesOnScrollEvent,
                                          skipsZeroForcedChange: indirectInput.skipsZeroForcedChange)
        }
        profile.catchStop = catchStop == .nextFrame ? .nextFrame : .presented
        profile.catchFlight = .sampledFlight
        profile.flickStreak = accumulatesFlickStreak
        profile.streakResetPolicy = .afterDeceleration
        if releaseVelocityMapping.map({ $0 == .touchMove }) ?? usesScrollViewVelocityBlend {
            profile.releaseVelocitySource = .suppliedLastMoves
        }
        profile.zeroReleaseVelocity = releaseVelocityMapping == nil ? .useReplayVelocitySource : .stop
        profile.usesLastMovesVelocityForReveal = usesScrollViewVelocityBlend
        profile.releaseAxis = releaseSamplesVerticalAxisOnly ? .vertical : .both
        profile.flightSampleRate = integratesFlightAt120Hz ? 120 : nil
        profile.flightFrameCadence = requestsMaximumRefreshRate
            ? .interpolated(rate: Double(LoomFrameClock.motionSampleRate)) : .nativeDisplay
        profile.replayFlightSampleRate = requestsMaximumRefreshRate ? nil : 120
        profile.settleProbeFraction = releaseProbeFrameFraction
        profile.releaseDrive = releaseDrive == .layerKeyframes ? .backendTrack : .perFrame
        profile.catchesOnContact = catchesMotionOnTouchDown
        profile.usesGestureRelativeTranslation = usesRecognizerRelativeTranslation
        profile.prefersMaximumRefreshRate = requestsMaximumRefreshRate
        profile.shouldStopRelease = shouldStopRelease
        return profile
    }
}

extension LoomView {
    public var touchScrollConfiguration: ((Element) -> LoomTouchScrollConfiguration?)? {
        get { touchScrollConfigurationStorage }
        set {
            touchScrollConfigurationStorage = newValue
            scrollRegistryChanged()
        }
    }

    @available(*, deprecated, renamed: "onScrollRelease")
    public var onTouchRelease: ((Element, LoomTouchReleaseReport) -> Void)? {
        get { legacyTouchRelease }
        set {
            legacyTouchRelease = newValue
            layerScroll?.legacyReleaseObserver = nil
            guard let newValue else { return }
            layerScrollMotion.legacyReleaseObserver = { scroll, report in
                newValue(scroll, LoomTouchReleaseReport(recognizerVelocity: report.inputVelocity, usedVelocity: report.usedVelocity,
                                                        decelerates: report.decelerates, vScale: report.velocityScale, streak: report.streak))
            }
        }
    }

    func platformScrollPhysics(for scroll: Element, input: LoomScrollInputKind) -> LoomScrollPhysicsProfile? {
        touchScrollConfiguration?(scroll)?.physicsProfile(for: input)
    }

    func scrollRegistryChanged() { refreshIndirectScrollTypes() }

    func scrollInputKind(for event: LoomInputEvent) -> LoomScrollInputKind {
        touchScrollPanSample?.input ?? (event.phase.isEmpty ? .wheel : .touch)
    }
}

extension LoomView {
    public func isDisplayLinkDrivenScrollRelease(in scroll: Element) -> Bool {
        isPerFrameScrollRelease(in: scroll)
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
              let profile = scrollPhysicsProfile(for: scroll, input: indirect ? .precisePointer : .touch),
              let samplePhase = phase.scrollDragPhase else { return false }
        let motion = layerScrollMotion
        switch phase {
        case .mayBegin:
            if profile.flickStreak { motion.beginTouchTracking(scroll, at: timestamp) }
            motion.catchScrollGlide(reason: "touch-replay contact", input: indirect ? .precisePointer : .touch, at: timestamp, usesSampleTime: true)
            touchScrollHysteresis = .zero
        case .began:
            motion.catchScrollGlide(reason: "touch-replay began", input: indirect ? .precisePointer : .touch, at: timestamp, usesSampleTime: true)
            touchScrollHysteresis = CGPoint(x: copysign(min(abs(translation.x), 10), translation.x),
                                            y: copysign(min(abs(translation.y), 10), translation.y))
        case .changed, .ended, .cancelled:
            guard motion.latched === scroll, motion.state(scroll).touchDriver.drag != nil else { return false }
        default:
            return false
        }
        let travel = CGPoint(x: translation.x - touchScrollHysteresis.x, y: translation.y - touchScrollHysteresis.y)
        let sample = LoomScrollDragSample(translation: travel, velocity: velocity, time: timestamp, phase: samplePhase,
                                         input: indirect ? .precisePointer : .touch, lastMovesVelocity: touchMoveVelocity,
                                         gestureTranslation: profile.usesGestureRelativeTranslation || profile.flickStreak ? translation : nil,
                                         usesSampleTime: true)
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

extension LoomLayerScrollMotion {
    func suppliedDragSample(for phase: LoomInputEvent.Phase) -> LoomScrollDragSample? {
        guard let view else { return nil }
        return phase == .began ? view.touchScrollPanStart ?? view.touchScrollPanSample : view.touchScrollPanSample
    }

    func markSuppliedDragClaimed() { view?.touchScrollPanOwnsScroll = true }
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
