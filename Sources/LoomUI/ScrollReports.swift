import Foundation
import LoomCore

public struct LoomGlideEdgeArrival: Equatable {
    public let time: TimeInterval
    public let velocity: CGFloat
}

public struct LoomGlidePlanReport {
    public enum Kind: Equatable { case release, retarget, brake }

    public let id: UInt64
    public let kind: Kind
    public let times: [TimeInterval]
    public let offsets: [CGFloat]
    public let edgeArrival: LoomGlideEdgeArrival?
}

public struct LoomScrollReleaseReport: Equatable {
    public let input: LoomScrollInputKind
    public let inputVelocity: CGFloat
    public let usedVelocity: CGFloat
    public let decelerates: Bool
    public let velocityScale: CGFloat
    public let streak: Int
}

@available(*, deprecated, message: "Use LoomScrollReleaseReport for new code.")
public struct LoomTouchReleaseReport: Equatable {
    public let recognizerVelocity: CGFloat
    public let usedVelocity: CGFloat
    public let decelerates: Bool
    public let vScale: CGFloat
    public let streak: Int
}

extension LoomView {
    public var onScrollGlidePlanChanged: ((Element, LoomGlidePlanReport?) -> Void)? {
        get { layerScroll?.glide.onPlanReportChanged }
        set { if newValue != nil || layerScroll != nil { layerScrollMotion.glide.onPlanReportChanged = newValue } }
    }

    public func scrollGlidePlan(of scroll: Element) -> LoomGlidePlanReport? {
        (scroll.renderObject as? ScrollLayer)?.glidePlanPublication?.report
    }

    public var onUserScrollStep: ((Element, CGFloat, TimeInterval) -> Void)? {
        get { layerScroll?.onUserScrollStep }
        set { if newValue != nil || layerScroll != nil { layerScrollMotion.onUserScrollStep = newValue } }
    }

    public var onScrollRelease: ((Element, LoomScrollReleaseReport) -> Void)? {
        get { layerScroll?.onScrollRelease }
        set { if newValue != nil || layerScroll != nil { layerScrollMotion.onScrollRelease = newValue } }
    }

    public func isPerFrameScrollRelease(in scroll: Element) -> Bool {
        guard let glide = layerScroll?.glide, glide.owned, glide.element === scroll else { return false }
        return glide.continuesStepping != nil
    }
}
