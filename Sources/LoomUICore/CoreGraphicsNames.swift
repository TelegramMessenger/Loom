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
#endif
