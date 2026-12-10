import Foundation
import LoomGeometry
#if canImport(QuartzCore)
import QuartzCore

package func LoomCATransformValue(_ transform: CATransform3D) -> NSValue { NSValue(caTransform3D: transform) }

package func LoomCATransform(_ value: Any?) -> CATransform3D? { (value as? NSValue)?.caTransform3DValue }

package func LoomCGImageValue(_ value: Any?) -> LoomCGImage? {
    guard let value, CFGetTypeID(value as CFTypeRef) == CGImage.typeID else { return nil }
    return (value as! CGImage)
}

package func LoomCGColorValue(_ value: Any?) -> LoomCGColor? {
    guard let value, CFGetTypeID(value as CFTypeRef) == CGColor.typeID else { return nil }
    return (value as! CGColor)
}

package func LoomCGGradientMake(_ space: LoomCGColorSpace?, _ colors: [LoomCGColor], _ locations: [CGFloat]?) -> LoomCGGradient? {
    guard let locations else { return CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil) }
    return CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations)
}
#else
public typealias CFTimeInterval = Double
public typealias CFAbsoluteTime = Double

package func CFAbsoluteTimeGetCurrent() -> CFAbsoluteTime { Date().timeIntervalSinceReferenceDate }

package func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result { try body() }

package func LoomCATransformValue(_ transform: CATransform3D) -> CATransform3D { transform }

package func LoomCATransform(_ value: Any?) -> CATransform3D? { value as? CATransform3D }

package func LoomCGImageValue(_ value: Any?) -> LoomCGImage? { value as? LoomCGImage }

package func LoomCGColorValue(_ value: Any?) -> LoomCGColor? { value as? LoomCGColor }

package func LoomCGGradientMake(_ space: LoomCGColorSpace?, _ colors: [LoomCGColor], _ locations: [CGFloat]?) -> LoomCGGradient? {
    LoomCGGradient(colorsSpace: space, colors: colors, locations: locations)
}
#endif
