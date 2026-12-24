import Foundation

enum RadialProgressPresentationPolicy {
    enum PartDisplayDecision: Equatable {
        case skip
        case renderImmediate(cached: Bool, nextDrawn: Bool)
        case setNeedsDisplay
    }

    static func layerFrame(diameter: CGFloat) -> CGRect {
        CGRect(x: 0, y: 0, width: diameter, height: diameter)
    }

    static func needsLayerReset(frame: CGRect, currentBox: CGRect, relayout: Bool) -> Bool {
        frame != currentBox || relayout
    }

    static func isResting(time: Double, horizon: Double) -> Bool { time >= horizon }

    struct TickPlan: Equatable {
        let displayTime: Double
        let shouldStop: Bool
        let clearsFiniteSpin: Bool
    }

    static func partDisplayDecision(isSamePart: Bool, isFirst: Bool, resting: Bool, wasDrawn: Bool) -> PartDisplayDecision {
        if isSamePart { return .skip }
        let cached = resting || isFirst
        if cached || !wasDrawn { return .renderImmediate(cached: cached, nextDrawn: !cached) }
        return .setNeedsDisplay
    }

    static func waitsOutsideViewport(now: Double, horizon: Double, isInsideRoot: Bool, frameInRoot: CGRect, viewport: CGRect) -> Bool {
        guard now < horizon, isInsideRoot else { return false }
        return !frameInRoot.intersects(viewport)
    }

    static func tickPlan(time: Double, horizon: Double, finiteSpinShown: Bool) -> TickPlan {
        let shouldStop = time >= horizon
        return TickPlan(displayTime: min(time, horizon), shouldStop: shouldStop, clearsFiniteSpin: shouldStop && finiteSpinShown)
    }
}
