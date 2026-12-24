#if LOOM_PORTABLE
import Foundation
import LoomCoreAnimation

public struct LoomStageCurve: RawRepresentable, Hashable, LoomTransitionCurve {
    public static let linear = LoomStageCurve(rawValue: "linear")
    public static let easeIn = LoomStageCurve(rawValue: "easeIn")
    public static let easeOut = LoomStageCurve(rawValue: "easeOut")
    public static let easeInEaseOut = LoomStageCurve(rawValue: "easeInEaseOut")
    public static let spring = LoomStageCurve(rawValue: "spring")

    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    package var kind: LoomAnimationTiming.Kind {
        switch self {
        case .spring: return .spring(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5)
        case .easeInEaseOut: return .timing("easeInOut")
        default: return .timing(rawValue)
        }
    }
}

public struct LoomStageTiming: Hashable {
    let kind: LoomAnimationTiming.Kind

    public init(name: LoomStageCurve) {
        kind = name.kind
    }

    public init(controlPoints x1: Float, _ y1: Float, _ x2: Float, _ y2: Float) {
        kind = .bezier(Double(x1), Double(y1), Double(x2), Double(y2))
    }

    static func navigation(duration: TimeInterval) -> LoomAnimationTiming.Kind {
        let plan = NavigationLayout.spring(duration: duration)
        return .spring(mass: 3, stiffness: Double(plan.stiffness), damping: Double(plan.damping), springDuration: plan.duration)
    }
}

public typealias ContainedViewLayoutTransition = LoomLayoutTransition<LoomStageCurve>
typealias LoomStageTransaction = LoomLayerTransactions<LoomImmediateTransaction>
#endif
