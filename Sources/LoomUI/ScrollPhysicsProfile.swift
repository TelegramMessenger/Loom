import Foundation
import LoomCore

public enum LoomScrollInputKind: Hashable {
    case touch, precisePointer, wheel
}

public struct LoomScrollPhysicsProfile {
    public enum CatchStop: Equatable { case presented, nextFrame }
    public enum CatchFlight: Equatable { case anyBackendTrack, sampledFlight }
    public enum ReleaseVelocitySource: Equatable { case gesture, lastMoves, suppliedLastMoves }
    public enum ZeroReleaseVelocity: Equatable { case stop, useReplayVelocitySource }
    public enum ReleaseAxis: Equatable { case both, vertical }
    public enum ReleaseDrive: Equatable { case backendTrack, perFrame }
    public enum StreakResetPolicy: Equatable { case afterReleaseWhenStreakDisabled, afterDeceleration }
    public enum FlightFramePhase: Equatable { case contact, displayTarget }
    public enum FlightFrameCadence: Equatable { case display, nativeDisplay, interpolated(rate: Double) }

    public struct IndirectCatch: Equatable {
        public var catchesOnScrollEvent: Bool
        public var skipsZeroForcedChange: Bool

        public init(catchesOnScrollEvent: Bool = true, skipsZeroForcedChange: Bool = true) {
            self.catchesOnScrollEvent = catchesOnScrollEvent
            self.skipsZeroForcedChange = skipsZeroForcedChange
        }
    }

    public var decelerationRate: Double = 0.998
    public var bandCoefficient: Double = 0.55
    public var catchStop: CatchStop = .presented
    public var catchFlight: CatchFlight = .anyBackendTrack
    public var indirectCatch = IndirectCatch()
    public var flickStreak = false
    public var streakResetPolicy: StreakResetPolicy = .afterReleaseWhenStreakDisabled
    public var releaseVelocitySource: ReleaseVelocitySource = .gesture
    public var zeroReleaseVelocity: ZeroReleaseVelocity = .stop
    public var usesLastMovesVelocityForReveal: Bool?
    public var releaseAxis: ReleaseAxis = .both
    public var flightSampleRate: Double?
    public var flightFramePhase: FlightFramePhase = .displayTarget
    public var flightFrameCadence: FlightFrameCadence = .display
    public var replayFlightSampleRate: Double?
    public var settleProbeFraction: CGFloat?
    public var releaseDrive: ReleaseDrive = .backendTrack
    public var catchesOnContact = false
    public var usesGestureRelativeTranslation = false
    public var prefersMaximumRefreshRate = false
    public var shouldStopRelease: ((CGFloat) -> Bool)?

    public init() {}

    var rate: CGFloat {
        (0.001...0.9999).contains(decelerationRate) ? CGFloat(decelerationRate) : 0.998
    }

    var usableBandCoefficient: Double {
        bandCoefficient.isFinite && bandCoefficient > 0 ? bandCoefficient : ScrollRubberBandModel.touchHyperbolicCoefficient
    }

    var samplePeriod: TimeInterval? {
        flightSampleRate.flatMap { (1...1000).contains($0) ? 1 / $0 : nil }
    }

    var replaySamplePeriod: TimeInterval? {
        replayFlightSampleRate.flatMap { (1...1000).contains($0) ? 1 / $0 : nil }
    }
}

extension LoomView {
    func scrollPhysicsProfile(for scroll: Element, input: LoomScrollInputKind) -> LoomScrollPhysicsProfile? {
        scrollPhysics?(scroll, input) ?? platformScrollPhysics(for: scroll, input: input)
    }
}
