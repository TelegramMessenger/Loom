import Foundation

public struct LoomGlassSpecPolicy: Equatable {
    public let radius: CGFloat
    public let explicitRadius: CGFloat?
    public let tint: Value?
    public let tintAlpha: CGFloat
    public let colorAlpha: CGFloat?
    public let customTint: Bool
    public let appearance: String?
    public let shadow: Bool
    public let border: Bool
    public let forceBlur: Bool

    public init(_ value: Value, cornerRadius: CGFloat, backgroundLightness: @autoclosure () -> CGFloat) {
        let fields: LoomRecord?
        if case let .record(r) = value { fields = r } else { fields = nil }
        explicitRadius = Self.explicitRadius(fields)
        radius = Self.radius(fields, cornerRadius: cornerRadius)
        let alpha = Self.number("tintAlpha", fields)
        tint = fields?["tint"].flatMap { $0 == .null ? nil : $0 }
        customTint = tint != nil && fields?["customTint"]?.isTruthy == true
        colorAlpha = tint != nil && !customTint ? alpha : nil
        tintAlpha = colorAlpha == nil ? alpha ?? 0.3 : 0.3
        switch fields?["appearance"]?.text {
        case "dark": appearance = "dark"
        case "light": appearance = "light"
        case "chrome": appearance = backgroundLightness() < 0.5 ? "dark" : "light"
        default: appearance = nil
        }
        func enabled(_ key: String) -> Bool {
            guard let field = fields?[key], field != .null else { return true }
            return field.isTruthy
        }
        shadow = enabled("shadow")
        border = enabled("border")
        forceBlur = fields?["forceBlur"]?.isTruthy == true
    }

    private static func number(_ key: String, _ fields: LoomRecord?) -> CGFloat? {
        fields?[key]?.asDouble.flatMap { $0.isNaN ? nil : CGFloat($0) }
    }

    private static func explicitRadius(_ fields: LoomRecord?) -> CGFloat? {
        number("radius", fields) ?? number("cornerRadius", fields)
    }

    public static func radius(_ fields: LoomRecord?, cornerRadius: CGFloat) -> CGFloat {
        explicitRadius(fields) ?? (cornerRadius > 0 ? cornerRadius : 16)
    }

    public enum Tint: Equatable {
        case srgb(CGFloat, CGFloat, CGFloat, CGFloat)
        case themed(ColorRef?, defaultToken: String)
    }

    public static func glassTint(_ value: Value) -> Tint {
        if let list = value.asList, list.count == 3 || list.count == 4 {
            let c = list.map { CGFloat(max(0, min(1, $0.asDouble.flatMap { $0.isNaN ? nil : $0 } ?? 0))) }
            return .srgb(c[0], c[1], c[2], c.count == 4 ? c[3] : 1)
        }
        return .themed(ColorRef(value), defaultToken: "card")
    }

    public static func lightness(_ rgb: [CGFloat]) -> CGFloat {
        let weights = MetalGlassTintRule.lumaWeights
        return CGFloat(weights[0]) * rgb[0] + CGFloat(weights[1]) * rgb[1] + CGFloat(weights[2]) * rgb[2]
    }
}
