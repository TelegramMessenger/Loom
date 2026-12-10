import Foundation

public struct LoomMediaTimingFunctionName: Hashable, RawRepresentable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let linear = LoomMediaTimingFunctionName(rawValue: "linear")
    public static let easeIn = LoomMediaTimingFunctionName(rawValue: "easeIn")
    public static let easeOut = LoomMediaTimingFunctionName(rawValue: "easeOut")
    public static let easeInEaseOut = LoomMediaTimingFunctionName(rawValue: "easeInEaseOut")
    public static let `default` = LoomMediaTimingFunctionName(rawValue: "default")
}

public final class LoomMediaTimingFunction: Hashable, Sendable {
    package let curve: LoomTimingFunction

    public init(controlPoints c1x: Float, _ c1y: Float, _ c2x: Float, _ c2y: Float) {
        curve = LoomTimingFunction(Double(c1x), Double(c1y), Double(c2x), Double(c2y))
    }

    public convenience init(name: LoomMediaTimingFunctionName) {
        let named = LoomTimingFunction.named(name.rawValue)
        self.init(controlPoints: Float(named.x1), Float(named.y1), Float(named.x2), Float(named.y2))
    }

    public func getControlPoint(at index: Int, values: inout [Float]) {
        switch index {
        case 1:
            values[0] = Float(curve.x1)
            values[1] = Float(curve.y1)
        case 2:
            values[0] = Float(curve.x2)
            values[1] = Float(curve.y2)
        case 3:
            values[0] = 1
            values[1] = 1
        default:
            values[0] = 0
            values[1] = 0
        }
    }

    public static func == (lhs: LoomMediaTimingFunction, rhs: LoomMediaTimingFunction) -> Bool {
        lhs.curve == rhs.curve
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(curve)
    }
}
