public protocol LoomTransitionCurve {
    static var linear: Self { get }
    static var easeOut: Self { get }
    static var easeInEaseOut: Self { get }
    static var spring: Self { get }
}

public enum LoomLayoutTransition<Curve: LoomTransitionCurve> {
    case immediate
    case animated(duration: Double, curve: Curve)

    public var isAnimated: Bool {
        if case .animated = self { return true }
        return false
    }

    public var duration: Double {
        if case let .animated(duration, _) = self { return duration }
        return 0
    }

    public var timingFunction: Curve {
        if case let .animated(_, curve) = self { return curve }
        return .linear
    }

    public static func named(_ curve: String, duration: Double?) -> LoomLayoutTransition {
        guard let duration else { return .immediate }
        switch curve {
        case "easeInOut": return .animated(duration: duration, curve: .easeInEaseOut)
        case "linear": return .animated(duration: duration, curve: .linear)
        case "spring": return .animated(duration: duration, curve: .spring)
        default: return .animated(duration: duration, curve: .easeOut)
        }
    }
}
