import Foundation
import LoomCoreAnimation

@_spi(LoomDesktop) public struct LoomPageTurn {
    public struct Frame: Equatable {
        public let upperX: CGFloat
        public let lowerX: CGFloat
        public let backdrop: Double
        public let opacity: Double
    }

    private struct Track {
        let from: Double
        let to: Double
        let timing: LoomAnimationTiming

        func value(at elapsed: Double) -> Double { from + (to - from) * timing.progress(at: elapsed) }
    }

    public let duration: Double
    private let upper: Track
    private let lower: Track
    private let backdrop: Track
    private let opacity: Track

    public init(isPush: Bool, width: CGFloat, duration: Double, shown: Frame? = nil) {
        let geometry = LoomStageGeometry(width: width), page = LoomPageMetrics()
        let motion = geometry.scaled(duration), spring = NavigationLayout.timing(duration: motion)
        let plan = LoomTransitionPlan(isPush: isPush, geometry: geometry, incoming: page, outgoing: page, outgoingX: shown.map(isPush ? \.lowerX : \.upperX) ?? 0,
                                      interactiveX: shown.map(isPush ? \.upperX : \.lowerX), shift: nil)
        let staging = LoomTransitionStaging(isPush: isPush, interactive: shown != nil, duration: motion)
        let incoming = Track(from: plan.incomingFrom, to: plan.incomingTo, timing: spring), outgoing = Track(from: plan.outgoingFrom, to: plan.outgoingTo, timing: spring)
        (upper, lower) = isPush ? (incoming, outgoing) : (outgoing, incoming)
        let start = (isPush ? staging.incomingBackdrop : staging.outgoingBackdrop).map(Double.init) ?? shown?.backdrop ?? 1
        backdrop = Track(from: start, to: Double(staging.fade.opacity), timing: NavigationLayout.timing(duration: staging.fade.duration))
        opacity = Track(from: shown?.opacity ?? 1, to: isPush ? 1 : shown?.opacity ?? 1, timing: spring)
        self.duration = motion
    }

    public init(returningFrom shown: Frame, width: CGFloat, duration: Double) {
        let geometry = LoomStageGeometry(width: width), motion = geometry.scaled(duration), spring = NavigationLayout.timing(duration: motion)
        let rest = Self.swipe(by: 0, width: width).frame
        upper = Track(from: shown.upperX, to: rest.upperX, timing: spring)
        lower = Track(from: shown.lowerX, to: rest.lowerX, timing: spring)
        backdrop = Track(from: shown.backdrop, to: rest.backdrop, timing: spring)
        opacity = Track(from: shown.opacity, to: rest.opacity, timing: LoomAnimationTiming(kind: .timing("easeOut"), duration: motion / 2, delay: 0))
        self.duration = motion
    }

    public func frame(at elapsed: Double) -> Frame {
        Frame(upperX: upper.value(at: elapsed), lowerX: lower.value(at: elapsed), backdrop: backdrop.value(at: elapsed), opacity: opacity.value(at: elapsed))
    }

    public static func swipe(by distance: CGFloat, width: CGFloat) -> (frame: Frame, travelled: CGFloat) {
        let page = LoomPageMetrics(), swipe = LoomSwipeBackPlan(geometry: LoomStageGeometry(width: width), active: page, previous: page, shift: nil).frame(at: distance)
        return (Frame(upperX: swipe.activeX, lowerX: swipe.previousX, backdrop: 1, opacity: Double(swipe.activeOpacity)), swipe.travelled)
    }
}
