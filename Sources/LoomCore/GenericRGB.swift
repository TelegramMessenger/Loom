import Foundation

public enum LoomGenericRGB {
    private struct Primaries {
        let red: (Double, Double, Double)
        let green: (Double, Double, Double)
        let blue: (Double, Double, Double)

        func converted(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
            (clamped(red.0 * r + red.1 * g + red.2 * b),
             clamped(green.0 * r + green.1 * g + green.2 * b),
             clamped(blue.0 * r + blue.1 * g + blue.2 * b))
        }
    }

    private static let gamma = 1.8

    private static let fromLinearSRGB = Primaries(
        red: (0.9748595404, 0.0272938328, -0.0021534126),
        green: (-0.0200081405, 1.0542304567, -0.0342222652),
        blue: (0.0016837457, 0.0015554102, 0.9967608709)
    )

    private static let toLinearSRGB = Primaries(
        red: (1.0252417326, -0.0265452433, 0.0013035525),
        green: (0.0194007643, 0.9480088353, 0.0325903520),
        blue: (-0.0017621303, -0.0014344937, 1.0031965971)
    )

    public static func fromSRGB(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let (cr, cg, cb) = fromLinearSRGB.converted(linear(r), linear(g), linear(b))
        return (pow(cr, 1 / gamma), pow(cg, 1 / gamma), pow(cb, 1 / gamma))
    }

    public static func toSRGB(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let (cr, cg, cb) = toLinearSRGB.converted(pow(clamped(r), gamma), pow(clamped(g), gamma), pow(clamped(b), gamma))
        return (encoded(cr), encoded(cg), encoded(cb))
    }

    static func components(fromSRGB c: [Double]) -> [Double] {
        let (r, g, b) = fromSRGB(c[0], c[1], c[2])
        return [r, g, b, c[3]]
    }

    static func sRGBComponents(_ c: [Double]) -> [Double] {
        let (r, g, b) = toSRGB(c[0], c[1], c[2])
        return [r, g, b, c[3]]
    }

    private static func linear(_ value: Double) -> Double {
        let value = clamped(value)
        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    private static func encoded(_ value: Double) -> Double {
        value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
    }
}

private func clamped(_ value: Double) -> Double { max(0, min(1, value)) }

extension ColorRef {
    public static func blendedComponents(_ from: [Double], _ to: [Double], _ t: Double) -> [Double] {
        if t <= 0 { return from }
        if t >= 1 { return to }
        let a = LoomGenericRGB.fromSRGB(from[0], from[1], from[2])
        let b = LoomGenericRGB.fromSRGB(to[0], to[1], to[2])
        let (r, g, bl) = LoomGenericRGB.toSRGB(a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t)
        return [r, g, bl, from[3] + (to[3] - from[3]) * t]
    }

    public static func blendedHSBComponents(_ from: [Double], _ to: [Double], _ t: Double) -> [Double] {
        if t <= 0 { return from }
        if t >= 1 { return to }
        let mixed = LoomHSBColor(red: from[0], green: from[1], blue: from[2]).mixed(with: LoomHSBColor(red: to[0], green: to[1], blue: to[2]), by: t).rgb
        let (r, g, b) = LoomGenericRGB.toSRGB(mixed.red, mixed.green, mixed.blue)
        return [r, g, b, from[3] + (to[3] - from[3]) * t]
    }
}
