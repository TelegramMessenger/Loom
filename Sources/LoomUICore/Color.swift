import Foundation
import LoomGeometry

public enum LoomColorSpaceModel: Int32, Sendable {
    case unknown = -1
    case monochrome = 0
    case rgb = 1
}

public enum LoomColorRenderingIntent: Int32, Sendable {
    case defaultIntent, absoluteColorimetric, relativeColorimetric, perceptual, saturation
}

public final class LoomColorSpace: Hashable, Sendable {
    public static let sRGB = "kCGColorSpaceSRGB"
    public static let extendedSRGB = "kCGColorSpaceExtendedSRGB"
    public static let displayP3 = "kCGColorSpaceDisplayP3"
    public static let genericRGB = "kCGColorSpaceGenericRGB"
    public static let genericGray = "kCGColorSpaceGenericGray"
    public static let genericGrayGamma2_2 = "kCGColorSpaceGenericGrayGamma2_2"
    public static let deviceRGB = "kCGColorSpaceDeviceRGB"
    public static let deviceGray = "kCGColorSpaceDeviceGray"

    private enum Curve {
        case sRGB
        case gamma(Double, slope: Double)

        func decode(_ v: Double) -> Double {
            let a = abs(v)
            let linear: Double
            switch self {
            case .sRGB: linear = a <= 0.04045 ? a / 12.92 : pow((a + 0.055) / 1.055, 2.4)
            case let .gamma(g, slope):
                let toe = pow(slope, 1 / (g - 1))
                linear = a < toe ? a * slope : pow(a, g)
            }
            return v < 0 ? -linear : linear
        }

        func encode(_ v: Double) -> Double {
            let a = abs(v)
            let encoded: Double
            switch self {
            case .sRGB: encoded = a <= 0.0031308 ? a * 12.92 : 1.055 * pow(a, 1 / 2.4) - 0.055
            case let .gamma(g, slope):
                let toe = pow(slope, g / (g - 1))
                encoded = a < toe ? a / slope : pow(a, 1 / g)
            }
            return v < 0 ? -encoded : encoded
        }
    }

    private struct Primaries {
        let toXYZ: [[Double]]
        let fromXYZ: [[Double]]
        let luminance: [Double]

        init(red: (Double, Double), green: (Double, Double), blue: (Double, Double)) {
            let white = LoomColorSpace.chromaticity(0.3127, 0.3290)
            let columns = [red, green, blue].map { LoomColorSpace.chromaticity($0.0, $0.1) }
            let p = (0..<3).map { i in (0..<3).map { j in columns[j][i] } }
            let scale = LoomColorSpace.apply(LoomColorSpace.inverse(p), white)
            toXYZ = (0..<3).map { i in (0..<3).map { j in p[i][j] * scale[j] } }
            fromXYZ = LoomColorSpace.inverse(toXYZ)
            luminance = LoomColorSpace.multiply(LoomColorSpace.d65ToD50, toXYZ)[1]
        }
    }

    private static let sRGBPrimaries = Primaries(red: (0.64, 0.33), green: (0.30, 0.60), blue: (0.15, 0.06))
    private static let displayP3Primaries = Primaries(red: (0.68, 0.32), green: (0.265, 0.69), blue: (0.15, 0.06))
    private static let genericRGBPrimaries = Primaries(red: (0.63, 0.34), green: (0.295, 0.605), blue: (0.155, 0.077))

    private static let d65ToD50: [[Double]] = {
        let bradford: [[Double]] = [[0.8951, 0.2664, -0.1614], [-0.7502, 1.7135, 0.0367], [0.0389, -0.0685, 1.0296]]
        let source = apply(bradford, chromaticity(0.3127, 0.3290))
        let target = apply(bradford, chromaticity(0.3457, 0.3585))
        let gain = (0..<3).map { i in (0..<3).map { j in i == j ? target[i] / source[i] : 0 } }
        return multiply(inverse(bradford), multiply(gain, bradford))
    }()

    public let name: String?
    public let model: LoomColorSpaceModel
    private let curve: Curve
    private let primaries: Primaries?
    private let extended: Bool

    public var numberOfComponents: Int { model == .rgb ? 3 : 1 }

    public init?(name: String) {
        switch name {
        case Self.sRGB, Self.deviceRGB: (model, curve, primaries, extended) = (.rgb, .sRGB, Self.sRGBPrimaries, false)
        case Self.extendedSRGB: (model, curve, primaries, extended) = (.rgb, .sRGB, Self.sRGBPrimaries, true)
        case Self.displayP3: (model, curve, primaries, extended) = (.rgb, .sRGB, Self.displayP3Primaries, false)
        case Self.genericRGB: (model, curve, primaries, extended) = (.rgb, .gamma(1.8, slope: 1.0 / 16), Self.genericRGBPrimaries, false)
        case Self.genericGray: (model, curve, primaries, extended) = (.monochrome, .gamma(1.8, slope: 1.0 / 16), nil, false)
        case Self.genericGrayGamma2_2, Self.deviceGray: (model, curve, primaries, extended) = (.monochrome, .sRGB, nil, false)
        default: return nil
        }
        self.name = name
    }

    func stored(_ components: [CGFloat]) -> [CGFloat] {
        components.enumerated().map { index, value in
            index == components.count - 1 || !extended ? min(max(value, 0), 1) : value
        }
    }

    func convert(_ components: [CGFloat], to target: LoomColorSpace) -> [CGFloat] {
        let alpha = components[components.count - 1]
        let linear = components.dropLast().map { curve.decode(Double($0)) }
        let result: [Double]
        switch (primaries, target.primaries) {
        case let (source?, destination?):
            result = Self.apply(Self.multiply(destination.fromXYZ, source.toXYZ), linear)
        case let (source?, nil):
            result = [zip(source.luminance, linear).reduce(0) { $0 + $1.0 * $1.1 }]
        case (nil, .some):
            result = [linear[0], linear[0], linear[0]]
        case (nil, nil):
            result = [linear[0]]
        }
        return target.stored(result.map { CGFloat(target.curve.encode($0)) } + [alpha])
    }

    public static func == (lhs: LoomColorSpace, rhs: LoomColorSpace) -> Bool {
        lhs.name == rhs.name
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(name)
    }

    private static func chromaticity(_ x: Double, _ y: Double) -> [Double] {
        [x / y, 1, (1 - x - y) / y]
    }

    private static func apply(_ m: [[Double]], _ v: [Double]) -> [Double] {
        (0..<3).map { (i: Int) -> Double in
            let row: [Double] = m[i]
            return row[0] * v[0] + row[1] * v[1] + row[2] * v[2]
        }
    }

    private static func multiply(_ a: [[Double]], _ b: [[Double]]) -> [[Double]] {
        (0..<3).map { (i: Int) -> [Double] in
            apply(b.indices.map { (j: Int) -> [Double] in [b[0][j], b[1][j], b[2][j]] }, a[i])
        }
    }

    private static func inverse(_ m: [[Double]]) -> [[Double]] {
        let a = m[0][0], b = m[0][1], c = m[0][2], d = m[1][0], e = m[1][1], f = m[1][2], g = m[2][0], h = m[2][1], i = m[2][2]
        let x = e * i - f * h, y = f * g - d * i, z = d * h - e * g
        let det = a * x + b * y + c * z
        return [[x / det, (c * h - b * i) / det, (b * f - c * e) / det],
                [y / det, (a * i - c * g) / det, (c * d - a * f) / det],
                [z / det, (b * g - a * h) / det, (a * e - b * d) / det]]
    }
}

public final class LoomCoreColor: Hashable, Sendable {
    public let colorSpace: LoomColorSpace?
    private let values: [CGFloat]

    public var components: [CGFloat]? { values }
    public var numberOfComponents: Int { values.count }
    public var alpha: CGFloat { values[values.count - 1] }

    private init(space: LoomColorSpace, stored: [CGFloat]) {
        colorSpace = space
        values = stored
    }

    public init?(colorSpace space: LoomColorSpace, components: [CGFloat]) {
        guard components.count == space.numberOfComponents + 1 else { return nil }
        colorSpace = space
        values = space.stored(components)
    }

    public convenience init(gray: CGFloat, alpha: CGFloat) {
        let space = LoomColorSpace(name: LoomColorSpace.genericGray)!
        self.init(space: space, stored: space.stored([gray, alpha]))
    }

    public convenience init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        let space = LoomColorSpace(name: LoomColorSpace.genericRGB)!
        self.init(space: space, stored: space.stored([red, green, blue, alpha]))
    }

    public convenience init(srgbRed red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        let space = LoomColorSpace(name: LoomColorSpace.sRGB)!
        self.init(space: space, stored: space.stored([red, green, blue, alpha]))
    }

    public static let white = LoomCoreColor(colorSpace: LoomColorSpace(name: LoomColorSpace.genericGrayGamma2_2)!, components: [1, 1])!
    public static let black = LoomCoreColor(colorSpace: LoomColorSpace(name: LoomColorSpace.genericGrayGamma2_2)!, components: [0, 1])!
    public static let clear = LoomCoreColor(colorSpace: LoomColorSpace(name: LoomColorSpace.genericGrayGamma2_2)!, components: [0, 0])!

    public func converted(to space: LoomColorSpace, intent: LoomColorRenderingIntent, options: [String: Any]?) -> LoomCoreColor? {
        guard let source = colorSpace else { return nil }
        if source == space { return self }
        return LoomCoreColor(space: space, stored: source.convert(values, to: space))
    }

    public func copy(alpha: CGFloat) -> LoomCoreColor? {
        guard let space = colorSpace else { return nil }
        return LoomCoreColor(space: space, stored: space.stored(values.dropLast() + [alpha]))
    }

    public static func == (lhs: LoomCoreColor, rhs: LoomCoreColor) -> Bool {
        lhs.colorSpace == rhs.colorSpace && lhs.values == rhs.values
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(colorSpace)
        hasher.combine(values)
    }
}
