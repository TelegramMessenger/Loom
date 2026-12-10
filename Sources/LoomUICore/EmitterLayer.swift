#if canImport(QuartzCore)
import QuartzCore

public typealias LoomCAReplicatorLayer = CAReplicatorLayer
public typealias LoomCATextLayer = CATextLayer
public typealias LoomCATransformLayer = CATransformLayer
public typealias LoomCAEmitterLayer = CAEmitterLayer
public typealias LoomCAEmitterCell = CAEmitterCell
public typealias LoomCAEmitterBehavior = NSObject
#else
import Foundation
import LoomGeometry

public typealias LoomCAReplicatorLayer = LoomCoreReplicatorLayer
public typealias LoomCATransformLayer = LoomCoreTransformLayer
public typealias LoomCAEmitterLayer = LoomCoreEmitterLayer
public typealias LoomCAEmitterCell = LoomCoreEmitterCell
public typealias LoomCAEmitterBehavior = LoomCoreEmitterBehavior

open class LoomCoreReplicatorLayer: LoomCoreLayer {
    open var instanceCount = 1
    open var instanceTransform = LoomTransform3D.identity
    open var instanceDelay: Double = 0
    open var instanceColor: LoomCGColor?
    open var instanceRedOffset: Float = 0
    open var instanceGreenOffset: Float = 0
    open var instanceBlueOffset: Float = 0
    open var instanceAlphaOffset: Float = 0
    open var preservesDepth = false
}

open class LoomCoreTransformLayer: LoomCoreLayer {}

public final class LoomCoreEmitterBehavior {
    private var values: [String: Any] = [:]

    public init() {}

    public func value(forKey key: String) -> Any? { values[key] }

    public func setValue(_ value: Any?, forKey key: String) { values[key] = value }
}

public final class LoomCoreEmitterCell {
    private var values: [String: Any] = [:]
    public var name: String?
    public var contents: Any?
    public var contentsScale: CGFloat = 1
    public var color: LoomCGColor?
    public var birthRate: Float = 0
    public var lifetime: Float = 0
    public var lifetimeRange: Float = 0
    public var velocity: CGFloat = 0
    public var velocityRange: CGFloat = 0
    public var emissionLongitude: CGFloat = 0
    public var emissionRange: CGFloat = 0
    public var spin: CGFloat = 0
    public var spinRange: CGFloat = 0
    public var scale: CGFloat = 1
    public var scaleRange: CGFloat = 0
    public var scaleSpeed: CGFloat = 0
    public var alphaRange: Float = 0
    public var alphaSpeed: Float = 0
    public var redRange: Float = 0
    public var greenRange: Float = 0
    public var blueRange: Float = 0
    public var xAcceleration: CGFloat = 0
    public var yAcceleration: CGFloat = 0

    public init() {}

    public func value(forKey key: String) -> Any? { values[key] }

    public func setValue(_ value: Any?, forKey key: String) { values[key] = value }

    public func copy() -> Any {
        let cell = LoomCoreEmitterCell()
        cell.values = values
        cell.name = name
        cell.contents = contents
        cell.contentsScale = contentsScale
        cell.color = color
        cell.birthRate = birthRate
        cell.lifetime = lifetime
        cell.lifetimeRange = lifetimeRange
        cell.velocity = velocity
        cell.velocityRange = velocityRange
        cell.emissionLongitude = emissionLongitude
        cell.emissionRange = emissionRange
        cell.spin = spin
        cell.spinRange = spinRange
        cell.scale = scale
        cell.scaleRange = scaleRange
        cell.scaleSpeed = scaleSpeed
        cell.alphaRange = alphaRange
        cell.alphaSpeed = alphaSpeed
        cell.redRange = redRange
        cell.greenRange = greenRange
        cell.blueRange = blueRange
        cell.xAcceleration = xAcceleration
        cell.yAcceleration = yAcceleration
        return cell
    }
}

open class LoomCoreEmitterLayer: LoomCoreLayer {
    open var emitterCells: [LoomCoreEmitterCell]?
    open var emitterPosition = CGPoint.zero
    open var emitterSize = CGSize.zero
    open var emitterShape: LoomCAEmitterLayerEmitterShape = .point
    open var emitterMode: LoomCAEmitterLayerEmitterMode = .volume
    open var renderMode: LoomCAEmitterLayerRenderMode = .unordered
    open var birthRate: Float = 1
    open var lifetime: Float = 1
    open var velocity: Float = 1
    open var scale: Float = 1
    open var seed: UInt32 = 0

    open override func setValue(_ value: Any?, forKeyPath keyPath: String) {
        let parts = keyPath.split(separator: ".")
        guard parts.count == 3, parts[0] == "emitterCells", let cell = emitterCells?.first(where: { $0.name.map { $0 == parts[1] } ?? false }) else {
            super.setValue(value, forKeyPath: keyPath)
            return
        }
        let number = LoomPresented.number(value)
        switch parts[2] {
        case "color": cell.color = value as? LoomCGColor
        case "contents": cell.contents = value
        case "birthRate": if let number { cell.birthRate = Float(number) }
        case "lifetime": if let number { cell.lifetime = Float(number) }
        case "velocity": if let number { cell.velocity = CGFloat(number) }
        case "emissionLongitude": if let number { cell.emissionLongitude = CGFloat(number) }
        case "scale": if let number { cell.scale = CGFloat(number) }
        default: break
        }
    }
}
#endif
