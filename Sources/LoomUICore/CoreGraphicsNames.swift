#if canImport(CoreGraphics)
import CoreGraphics

public typealias LoomCGColor = CGColor
public typealias LoomCGColorSpace = CGColorSpace
public typealias LoomCGImage = CGImage
public typealias LoomCGDataProvider = CGDataProvider
public typealias LoomCGPath = CGPath
public typealias LoomCGMutablePath = CGMutablePath
public typealias LoomCGGradient = CGGradient
public typealias LoomCGContext = CGContext

public typealias LoomCGLineJoin = CGLineJoin
public typealias LoomCGLineCap = CGLineCap
public typealias LoomCGPathFillRule = CGPathFillRule
public typealias LoomCGBlendMode = CGBlendMode
public typealias LoomCGGradientDrawingOptions = CGGradientDrawingOptions
public typealias LoomCGImageAlphaInfo = CGImageAlphaInfo
public typealias LoomCGBitmapInfo = CGBitmapInfo
public typealias LoomCGGlyph = CGGlyph

@inlinable public func LoomCGColorSpaceCreateDeviceRGB() -> LoomCGColorSpace { CGColorSpaceCreateDeviceRGB() }
@inlinable public func LoomCGColorSpaceCreateDeviceGray() -> LoomCGColorSpace { CGColorSpaceCreateDeviceGray() }

public extension CGColor {
    static func loomSRGB(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) -> CGColor {
        if #available(macOS 10.15, *) { return CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
        if let space = CGColorSpace(name: CGColorSpace.sRGB), let color = CGColor(colorSpace: space, components: [red, green, blue, alpha]) {
            return color
        }
        return CGColor(red: red, green: green, blue: blue, alpha: alpha)
    }
}
#else
import Foundation

public typealias LoomCGColor = LoomCoreColor
public typealias LoomCGColorSpace = LoomColorSpace
public typealias LoomCGImage = LoomCoreImage
public typealias LoomCGDataProvider = LoomDataProvider
public typealias LoomCGPath = LoomPath
public typealias LoomCGMutablePath = LoomMutablePath
public typealias LoomCGGradient = LoomGradient
public typealias LoomCGContext = LoomGraphicsContext

public typealias LoomCGLineJoin = LoomLineJoin
public typealias LoomCGLineCap = LoomLineCap
public typealias LoomCGPathFillRule = LoomPathFillRule
public typealias LoomCGBlendMode = LoomBlendMode
public typealias LoomCGGradientDrawingOptions = LoomGradientDrawingOptions
public typealias LoomCGImageAlphaInfo = LoomImageAlphaInfo
public typealias LoomCGBitmapInfo = LoomBitmapInfo
public typealias LoomCGGlyph = UInt16

public func LoomCGColorSpaceCreateDeviceRGB() -> LoomCGColorSpace { LoomColorSpace(name: LoomColorSpace.deviceRGB)! }
public func LoomCGColorSpaceCreateDeviceGray() -> LoomCGColorSpace { LoomColorSpace(name: LoomColorSpace.deviceGray)! }

public extension LoomCoreColor {
    static func loomSRGB(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) -> LoomCoreColor {
        LoomCoreColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }
}
#endif
