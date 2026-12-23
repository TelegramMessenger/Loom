import Foundation
import LoomCore

public struct LoomPageMetrics: Equatable {
    public var keepLeft: CGFloat
    public var keepIn: Bool
    public var insetLeft: CGFloat
    public var fullSlide: Bool
    public var opaque: Bool

    public init(keepLeft: CGFloat = 0, keepIn: Bool = false, insetLeft: CGFloat = 0, fullSlide: Bool = false, opaque: Bool = true) {
        self.keepLeft = keepLeft
        self.keepIn = keepIn
        self.insetLeft = insetLeft
        self.fullSlide = fullSlide
        self.opaque = opaque
    }

    public func keptLeft(in width: CGFloat) -> CGFloat {
        NavigationLayout.evaluate("anchor", [.double(width), .double(keepLeft)]).dimension("x")
    }
}

public struct LoomStageGeometry: Equatable {
    public var width: CGFloat
    public var exitX: CGFloat
    public var slotLeading: CGFloat
    public var slotTrailing: CGFloat

    public init(width: CGFloat, exitX: CGFloat? = nil, slotLeading: CGFloat = 0, slotTrailing: CGFloat = 0) {
        self.width = width
        self.exitX = exitX ?? width
        self.slotLeading = slotLeading
        self.slotTrailing = slotTrailing
    }

    private var layout: LoomRecord {
        NavigationLayout.evaluate("stage", [.double(width), .double(slotLeading), .double(slotTrailing)])
    }

    public var slotWidth: CGFloat { layout.dimension("slot") }

    public func scaled(_ base: TimeInterval) -> TimeInterval {
        base * Double(layout.dimension("durationScale"))
    }
}

public struct LoomTransitionPlan: Equatable {
    public var incomingFrom: CGFloat
    public var incomingTo: CGFloat
    public var outgoingFrom: CGFloat
    public var outgoingTo: CGFloat

    public init(incomingFrom: CGFloat, incomingTo: CGFloat, outgoingFrom: CGFloat, outgoingTo: CGFloat) {
        self.incomingFrom = incomingFrom
        self.incomingTo = incomingTo
        self.outgoingFrom = outgoingFrom
        self.outgoingTo = outgoingTo
    }

    init(isPush: Bool, geometry: LoomStageGeometry, incoming: LoomPageMetrics, outgoing: LoomPageMetrics, outgoingX: CGFloat, interactiveX: CGFloat?, shift: CGFloat?) {
        let plan = NavigationLayout.evaluate("transition", [.bool(isPush), .double(geometry.width), .double(geometry.exitX),
            .double(geometry.slotWidth), .double(incoming.keepLeft), .double(outgoing.keepLeft), .double(incoming.insetLeft),
            .double(outgoingX), interactiveX.map { .double($0) } ?? .null, .bool(isPush ? incoming.fullSlide : outgoing.fullSlide),
            shift.map { .double($0) } ?? .null])
        incomingFrom = plan.dimension("start")
        incomingTo = plan.dimension("end")
        outgoingFrom = plan.dimension("origin")
        outgoingTo = plan.dimension("target")
    }
}
