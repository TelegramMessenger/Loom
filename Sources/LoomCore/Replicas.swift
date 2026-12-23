import Foundation
import LoomGeometry

public struct LoomReplicas: Equatable {
    public let count: Int
    public let x: CGFloat
    public let y: CGFloat
    public let rotation: CGFloat
    public let scale: CGFloat
    public let delay: Double
    public let opacityStep: Double

    public init?(_ value: Value, limit: Int) {
        guard value != .null else { return nil }
        func number(_ names: String..., default fallback: CGFloat) -> CGFloat {
            guard case let .record(fields) = value else { return fallback }
            return names.lazy.compactMap { fields[$0]?.asCoordinate }.first ?? fallback
        }
        let count = number("count", "value", default: value.asDouble.map { CGFloat($0) } ?? 1)
        self.count = count.isNaN ? 1 : Int(max(1, min(count, CGFloat(limit))))
        x = number("x", default: 0)
        y = number("y", default: 0)
        rotation = number("rotation", default: 0) * .pi / 180
        scale = number("scale", default: 1)
        delay = Double(number("delay", default: 0))
        opacityStep = Double(number("opacity", "alpha", default: 0))
    }

    public static func limit(_ trust: LoomTrust) -> Int { trust == .untrusted ? 64 : 1000 }

    public func opacity(_ copy: Int) -> Double { max(0, min(1, 1 + Double(copy) * opacityStep)) }
}
