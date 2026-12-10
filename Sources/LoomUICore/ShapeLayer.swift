import Foundation
import LoomGeometry

public struct LoomShapeLayerFillRule: Hashable, RawRepresentable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let nonZero = LoomShapeLayerFillRule(rawValue: "non-zero")
    public static let evenOdd = LoomShapeLayerFillRule(rawValue: "even-odd")
}

package struct LoomShapeLook {
    package var path: LoomCGPath?
    package var fillColor: LoomCGColor? = LoomLayerLook.opaqueBlack
    package var strokeColor: LoomCGColor?
    package var lineWidth: CGFloat = 1
    package var miterLimit: CGFloat = 10
    package var lineCap: LoomCAShapeLayerLineCap = .butt
    package var lineJoin: LoomCAShapeLayerLineJoin = .miter
    package var strokeStart: CGFloat = 0
    package var strokeEnd: CGFloat = 1
    package var lineDashPhase: CGFloat = 0
    package var lineDashPattern: [NSNumber]?
    package var fillRule: LoomCAShapeLayerFillRule = .nonZero
}

open class LoomCoreShapeLayer: LoomCoreLayer {
    private var shape = LoomShapeLook()

    public override init() {
        super.init()
    }

    public override init(layer: Any) {
        super.init(layer: layer)
    }

#if !canImport(QuartzCore)
    open override func presentationCopy() -> LoomCoreLayer { LoomCoreShapeLayer(layer: self) }

    open override func presentation() -> LoomCoreShapeLayer? { super.presentation() as? LoomCoreShapeLayer }
#endif

    override func adopt(_ source: LoomCoreLayer) {
        super.adopt(source)
        if let source = source as? LoomCoreShapeLayer { shape = source.shape }
    }

    package var shapeLook: LoomShapeLook { shape }

    private func set<Value: Equatable>(_ event: String, _ property: WritableKeyPath<LoomShapeLook, Value>, _ value: Value) {
        let action = actionForChange(event, .shape, shape[keyPath: property] != value)
        shape[keyPath: property] = value
        run(action, event)
    }

    open var path: LoomCGPath? {
        get { shape.path }
        set { set("path", \.path, newValue) }
    }

    open var fillColor: LoomCGColor? {
        get { shape.fillColor }
        set { set("fillColor", \.fillColor, newValue) }
    }

    open var strokeColor: LoomCGColor? {
        get { shape.strokeColor }
        set { set("strokeColor", \.strokeColor, newValue) }
    }

    open var lineWidth: CGFloat {
        get { shape.lineWidth }
        set { set("lineWidth", \.lineWidth, newValue) }
    }

    open var miterLimit: CGFloat {
        get { shape.miterLimit }
        set { set("miterLimit", \.miterLimit, newValue) }
    }

    open var lineCap: LoomCAShapeLayerLineCap {
        get { shape.lineCap }
        set { set("lineCap", \.lineCap, newValue) }
    }

    open var lineJoin: LoomCAShapeLayerLineJoin {
        get { shape.lineJoin }
        set { set("lineJoin", \.lineJoin, newValue) }
    }

    open var strokeStart: CGFloat {
        get { shape.strokeStart }
        set { set("strokeStart", \.strokeStart, newValue) }
    }

    open var strokeEnd: CGFloat {
        get { shape.strokeEnd }
        set { set("strokeEnd", \.strokeEnd, newValue) }
    }

    open var lineDashPhase: CGFloat {
        get { shape.lineDashPhase }
        set { set("lineDashPhase", \.lineDashPhase, newValue) }
    }

    open var lineDashPattern: [NSNumber]? {
        get { shape.lineDashPattern }
        set { set("lineDashPattern", \.lineDashPattern, newValue) }
    }

    open var fillRule: LoomCAShapeLayerFillRule {
        get { shape.fillRule }
        set { set("fillRule", \.fillRule, newValue) }
    }

    #if !canImport(QuartzCore)
    override func present(into copy: LoomCoreLayer, _ keys: [String]) {
        guard let copy = copy as? LoomCoreShapeLayer else { return }
        copy.shape.fillColor = shownColor(keys, "fillColor", shape.fillColor)
        copy.shape.strokeColor = shownColor(keys, "strokeColor", shape.strokeColor)
        copy.shape.lineWidth = shownNumber(keys, "lineWidth", shape.lineWidth)
        copy.shape.miterLimit = shownNumber(keys, "miterLimit", shape.miterLimit)
        copy.shape.strokeStart = shownNumber(keys, "strokeStart", shape.strokeStart)
        copy.shape.strokeEnd = shownNumber(keys, "strokeEnd", shape.strokeEnd)
        copy.shape.lineDashPhase = shownNumber(keys, "lineDashPhase", shape.lineDashPhase)
    }

    override func value(of event: String, animatedBy keys: [String]?) -> Any? {
        switch event {
        case "fillColor": return shownColor(keys, event, shape.fillColor)
        case "strokeColor": return shownColor(keys, event, shape.strokeColor)
        case "lineWidth": return NSNumber(value: Double(shownNumber(keys, event, shape.lineWidth)))
        case "miterLimit": return NSNumber(value: Double(shownNumber(keys, event, shape.miterLimit)))
        case "strokeStart": return NSNumber(value: Double(shownNumber(keys, event, shape.strokeStart)))
        case "strokeEnd": return NSNumber(value: Double(shownNumber(keys, event, shape.strokeEnd)))
        case "lineDashPhase": return NSNumber(value: Double(shownNumber(keys, event, shape.lineDashPhase)))
        default: return super.value(of: event, animatedBy: keys)
        }
    }
    #endif
}
