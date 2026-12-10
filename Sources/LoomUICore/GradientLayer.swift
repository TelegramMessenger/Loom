import Foundation
import LoomGeometry

public struct LoomGradientLayerType: Hashable, RawRepresentable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let axial = LoomGradientLayerType(rawValue: "axial")
    public static let radial = LoomGradientLayerType(rawValue: "radial")
    public static let conic = LoomGradientLayerType(rawValue: "conic")
}

package struct LoomGradientLook {
    package var colors: [Any]?
    package var locations: [NSNumber]?
    package var startPoint = CGPoint(x: 0.5, y: 0)
    package var endPoint = CGPoint(x: 0.5, y: 1)
    package var type: LoomCAGradientLayerType = .axial
}

open class LoomCoreGradientLayer: LoomCoreLayer {
    private var gradient = LoomGradientLook()

    public override init() {
        super.init()
    }

    public override init(layer: Any) {
        super.init(layer: layer)
    }

#if !canImport(QuartzCore)
    open override func presentationCopy() -> LoomCoreLayer { LoomCoreGradientLayer(layer: self) }

    open override func presentation() -> LoomCoreGradientLayer? { super.presentation() as? LoomCoreGradientLayer }
#endif

    override func adopt(_ source: LoomCoreLayer) {
        super.adopt(source)
        if let source = source as? LoomCoreGradientLayer { gradient = source.gradient }
    }

    package var gradientLook: LoomGradientLook { gradient }

    private func set<Value>(_ event: String, _ property: WritableKeyPath<LoomGradientLook, Value>, _ value: Value, _ changed: Bool) {
        let action = actionForChange(event, .gradient, changed)
        gradient[keyPath: property] = value
        run(action, event)
    }

    open var colors: [Any]? {
        get { gradient.colors }
        set { set("colors", \.colors, newValue, !Self.same(gradient.colors, newValue)) }
    }

    open var locations: [NSNumber]? {
        get { gradient.locations }
        set { set("locations", \.locations, newValue, gradient.locations != newValue) }
    }

    open var startPoint: CGPoint {
        get { gradient.startPoint }
        set { set("startPoint", \.startPoint, newValue, gradient.startPoint != newValue) }
    }

    open var endPoint: CGPoint {
        get { gradient.endPoint }
        set { set("endPoint", \.endPoint, newValue, gradient.endPoint != newValue) }
    }

    open var type: LoomCAGradientLayerType {
        get { gradient.type }
        set { set("type", \.type, newValue, gradient.type != newValue) }
    }

    private static func same(_ a: [Any]?, _ b: [Any]?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        guard a.count == b.count else { return false }
        for i in a.indices where LoomPresented.color(a[i]) != LoomPresented.color(b[i]) { return false }
        return true
    }

    package static func colorValues(_ v: Any?) -> [LoomColorValue]? {
        guard let list = v as? [Any] else { return nil }
        var values: [LoomColorValue] = []
        values.reserveCapacity(list.count)
        for item in list {
            guard let value = LoomPresented.color(item) else { return nil }
            values.append(value)
        }
        return values
    }

    package static func locationValues(_ v: Any?) -> [Double]? {
        guard let list = v as? [NSNumber] else { return nil }
        return list.map(\.doubleValue)
    }

    #if !canImport(QuartzCore)
    override func present(into copy: LoomCoreLayer, _ keys: [String]) {
        guard let copy = copy as? LoomCoreGradientLayer else { return }
        copy.gradient.colors = shownColors(keys)
        copy.gradient.locations = shownLocations(keys)
        copy.gradient.startPoint = shown(keys, "startPoint", gradient.startPoint, LoomPresented.point, LoomPresented.pointComponent)
        copy.gradient.endPoint = shown(keys, "endPoint", gradient.endPoint, LoomPresented.point, LoomPresented.pointComponent)
    }

    override func value(of event: String, animatedBy keys: [String]?) -> Any? {
        switch event {
        case "colors": return shownColors(keys)
        case "locations": return shownLocations(keys)
        case "startPoint": return shown(keys, event, gradient.startPoint, LoomPresented.point, LoomPresented.pointComponent)
        case "endPoint": return shown(keys, event, gradient.endPoint, LoomPresented.point, LoomPresented.pointComponent)
        default: return super.value(of: event, animatedBy: keys)
        }
    }

    private func shownColors(_ keys: [String]?) -> [Any]? {
        guard let keys, !keys.isEmpty else { return gradient.colors }
        let model = Self.colorValues(gradient.colors) ?? []
        guard let shown = LoomPresented.evaluate(self, keys, LoomTransaction.now(), model, "colors", decode: Self.colorValues, component: LoomPresented.noComponent),
              shown != model else { return gradient.colors }
        return shown.compactMap(LoomPresented.platformColor)
    }

    private func shownLocations(_ keys: [String]?) -> [NSNumber]? {
        guard let keys, !keys.isEmpty else { return gradient.locations }
        let model = Self.locationValues(gradient.locations) ?? []
        guard let shown = LoomPresented.evaluate(self, keys, LoomTransaction.now(), model, "locations", decode: Self.locationValues, component: LoomPresented.noComponent),
              shown != model else { return gradient.locations }
        return shown.map { NSNumber(value: $0) }
    }
    #endif
}
