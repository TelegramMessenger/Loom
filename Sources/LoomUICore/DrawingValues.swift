public enum LoomLineJoin: Int32, Sendable {
    case miter, round, bevel
}

public enum LoomLineCap: Int32, Sendable {
    case butt, round, square
}

public enum LoomPathFillRule: Int, Sendable {
    case winding, evenOdd
}

public enum LoomBlendMode: Int32, Sendable {
    case normal, multiply, screen, overlay, darken, lighten, colorDodge, colorBurn, softLight, hardLight, difference, exclusion
    case hue, saturation, color, luminosity
    case clear, copy, sourceIn, sourceOut, sourceAtop, destinationOver, destinationIn, destinationOut, destinationAtop, xor
    case plusDarker, plusLighter
}

public enum LoomInterpolationQuality: Int32, Sendable {
    case `default`, none, low, high, medium
}

public struct LoomGradientDrawingOptions: OptionSet, Hashable, Sendable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let drawsBeforeStartLocation = LoomGradientDrawingOptions(rawValue: 1)
    public static let drawsAfterEndLocation = LoomGradientDrawingOptions(rawValue: 2)
}

public enum LoomImageAlphaInfo: UInt32, Sendable {
    case none, premultipliedLast, premultipliedFirst, last, first, noneSkipLast, noneSkipFirst, alphaOnly
}

public struct LoomBitmapInfo: OptionSet, Hashable, Sendable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let alphaInfoMask = LoomBitmapInfo(rawValue: 0x1F)
    public static let floatInfoMask = LoomBitmapInfo(rawValue: 0xF00)
    public static let floatComponents = LoomBitmapInfo(rawValue: 1 << 8)
    public static let byteOrderMask = LoomBitmapInfo(rawValue: 0x7000)
    public static let byteOrderDefault = LoomBitmapInfo([])
    public static let byteOrder16Little = LoomBitmapInfo(rawValue: 1 << 12)
    public static let byteOrder32Little = LoomBitmapInfo(rawValue: 2 << 12)
    public static let byteOrder16Big = LoomBitmapInfo(rawValue: 3 << 12)
    public static let byteOrder32Big = LoomBitmapInfo(rawValue: 4 << 12)
}
