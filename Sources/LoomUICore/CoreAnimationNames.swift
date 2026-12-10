#if canImport(QuartzCore)
import QuartzCore

public typealias LoomCALayer = CALayer
public typealias LoomCALayerDelegate = CALayerDelegate
public typealias LoomCAAction = CAAction
public typealias LoomCAShapeLayer = CAShapeLayer
public typealias LoomCAGradientLayer = CAGradientLayer

public typealias LoomCAAnimation = CAAnimation
public typealias LoomCAPropertyAnimation = CAPropertyAnimation
public typealias LoomCABasicAnimation = CABasicAnimation
public typealias LoomCASpringAnimation = CASpringAnimation
public typealias LoomCAKeyframeAnimation = CAKeyframeAnimation
public typealias LoomCAAnimationGroup = CAAnimationGroup
public typealias LoomCATransition = CATransition
public typealias LoomCAAnimationDelegate = CAAnimationDelegate
public typealias LoomCAMediaTimingFunction = CAMediaTimingFunction
public typealias LoomCAMediaTimingFunctionName = CAMediaTimingFunctionName
public typealias LoomCAFrameRateRange = CAFrameRateRange
public typealias LoomCATransaction = CATransaction

public typealias LoomCACornerMask = CACornerMask
public typealias LoomCAEdgeAntialiasingMask = CAEdgeAntialiasingMask
public typealias LoomCALayerContentsGravity = CALayerContentsGravity
public typealias LoomCALayerCornerCurve = CALayerCornerCurve
public typealias LoomCALayerContentsFilter = CALayerContentsFilter
public typealias LoomCAGradientLayerType = CAGradientLayerType
public typealias LoomCAShapeLayerFillRule = CAShapeLayerFillRule
public typealias LoomCAShapeLayerLineJoin = CAShapeLayerLineJoin
public typealias LoomCAShapeLayerLineCap = CAShapeLayerLineCap
public typealias LoomCAEmitterLayerEmitterShape = CAEmitterLayerEmitterShape
public typealias LoomCAEmitterLayerEmitterMode = CAEmitterLayerEmitterMode
public typealias LoomCAEmitterLayerRenderMode = CAEmitterLayerRenderMode

public let LoomCATransitionKey = kCATransition

@inlinable public func LoomCACurrentMediaTime() -> CFTimeInterval {
    CACurrentMediaTime()
}
#else
import Dispatch
import Foundation

public typealias LoomCALayer = LoomCoreLayer
public typealias LoomCALayerDelegate = LoomLayerDelegate
public typealias LoomCAAction = LoomAction
public typealias LoomCAShapeLayer = LoomCoreShapeLayer
public typealias LoomCAGradientLayer = LoomCoreGradientLayer

public typealias LoomCAAnimation = LoomAnimation
public typealias LoomCAPropertyAnimation = LoomPropertyAnimation
public typealias LoomCABasicAnimation = LoomBasicAnimation
public typealias LoomCASpringAnimation = LoomSpringAnimation
public typealias LoomCAKeyframeAnimation = LoomKeyframeAnimation
public typealias LoomCAAnimationGroup = LoomAnimationGroup
public typealias LoomCATransition = LoomTransition
public typealias LoomCAAnimationDelegate = LoomAnimationDelegate
public typealias LoomCAMediaTimingFunction = LoomMediaTimingFunction
public typealias LoomCAMediaTimingFunctionName = LoomMediaTimingFunctionName
public typealias LoomCAFrameRateRange = LoomFrameRateRange
public typealias LoomCATransaction = LoomTransaction

public typealias LoomCACornerMask = LoomCornerMask
public typealias LoomCAEdgeAntialiasingMask = LoomEdgeAntialiasingMask
public typealias LoomCALayerContentsGravity = LoomLayerContentsGravity
public typealias LoomCALayerCornerCurve = LoomLayerCornerCurve
public typealias LoomCALayerContentsFilter = LoomLayerContentsFilter
public typealias LoomCAGradientLayerType = LoomGradientLayerType
public typealias LoomCAShapeLayerFillRule = LoomShapeLayerFillRule
public typealias LoomCAShapeLayerLineJoin = LoomShapeLayerLineJoin
public typealias LoomCAShapeLayerLineCap = LoomShapeLayerLineCap
public typealias LoomCAEmitterLayerEmitterShape = LoomEmitterLayerEmitterShape
public typealias LoomCAEmitterLayerEmitterMode = LoomEmitterLayerEmitterMode
public typealias LoomCAEmitterLayerRenderMode = LoomEmitterLayerRenderMode

public let LoomCATransitionKey = LoomTransitionKey

@inlinable public func LoomCACurrentMediaTime() -> TimeInterval {
    Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
}
#endif
