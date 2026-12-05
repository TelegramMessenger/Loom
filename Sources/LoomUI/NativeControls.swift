import LoomPlatform
import LoomCore

public protocol LoomNativeControl: AnyObject {
    var view: LoomPlatformView { get }
    func update(_ element: Element, theme: LoomTheme, animated: Bool)
    func frame(for rect: CGRect) -> CGRect
    var followsAncestorOpacity: Bool { get }
    var followsAncestorMotion: Bool { get }
}

public extension LoomNativeControl {
    func frame(for rect: CGRect) -> CGRect { rect }
    var followsAncestorOpacity: Bool { false }
    var followsAncestorMotion: Bool { false }
}

public protocol LoomNativePlaybackControl: LoomNativeControl {
    func setPlayable(_ playable: Bool)
}

public protocol LoomNativeMotionControl: LoomNativeControl {
    var appearanceSpringPivot: CGPoint? { get }
    func move(to frame: CGRect, curve: LoomCurve?)
}

public extension LoomNativeMotionControl {
    var appearanceSpringPivot: CGPoint? { nil }
}

public protocol LoomHostFramedControl: LoomNativeControl {
    func slotChanged(_ frame: CGRect)
}

public extension LoomHostFramedControl {
    func slotChanged(_ frame: CGRect) {}
}

public protocol LoomNativeTextInput: LoomNativeControl {
    var responder: LoomResponder? { get }
    var onSubmit: ((String) -> Void)? { get set }
    func shake()
    func shake(silent: Bool)
}

public extension LoomNativeTextInput {
    func shake(silent: Bool) { shake() }
}

public typealias LoomNativeControlFactory = (_ element: Element, _ changed: @escaping (Value) -> Void) -> LoomNativeControl?
public typealias LoomNativeControlMeasure = (_ element: Element, _ maxWidth: CGFloat) -> CGSize?

public struct LoomNativeControlMeasurement {
    public var size: CGSize
    public var bandTrim: CGFloat?

    public init(size: CGSize, bandTrim: CGFloat? = nil) {
        self.size = size
        self.bandTrim = bandTrim
    }
}

public typealias LoomNativeControlMeasurementProvider = (_ element: Element, _ maxWidth: CGFloat) -> LoomNativeControlMeasurement?

@available(*, deprecated, renamed: "LoomNativeControlMeasurementProvider")
public typealias LoomNativeControlMeasureWithBandTrim = LoomNativeControlMeasurementProvider

extension LoomNativeControlMeasurement {
    public static func sizeOnly(_ measure: @escaping LoomNativeControlMeasure) -> LoomNativeControlMeasurementProvider {
        { element, width in measure(element, width).map { Self(size: $0) } }
    }
}

final class LoomBandTrimCache {
    private struct Entry {
        weak var element: Element?
        let trim: CGFloat
    }

    private var entries: [ObjectIdentifier: Entry] = [:]

    subscript(element: Element) -> CGFloat? {
        get {
            let entry = entries[ObjectIdentifier(element)]
            return entry?.element === element ? entry?.trim : nil
        }
        set {
            entries[ObjectIdentifier(element)] = newValue.map { Entry(element: element, trim: $0) }
        }
    }

    func recycle() {
        entries = entries.filter { $0.value.element != nil }
    }

    func removeAll() { entries.removeAll(keepingCapacity: true) }

    func measuredTrim(in element: Element) -> CGFloat? {
        switch element.kind {
        case .media: return element.style.height == nil ? self[element] : nil
        case .scroll, .hscroll: return nil
        case .fits: return element.chosenAlternative.flatMap { measuredTrim(in: $0) }
        default: return element.layoutChildren.lazy.compactMap { self.measuredTrim(in: $0) }.max()
        }
    }
}

public struct LoomNativePreview {
    public var frame: CGRect
    public var image: CGImage?

    public init(frame: CGRect, image: CGImage?) {
        self.frame = frame
        self.image = image
    }
}

public typealias LoomNativeControlPreview = (_ element: Element, _ size: CGSize, _ scale: CGFloat) -> LoomNativePreview?

public struct LoomGlassSpec: Equatable {
    public var radius: CGFloat
    public var tint: CGColor?
    public var tintAlpha: CGFloat
    public var appearance: String?
    public var shadow: Bool
    public var border: Bool
    public var forceBlur: Bool
    public var customTint: Bool

    public init(radius: CGFloat, tint: CGColor? = nil, tintAlpha: CGFloat = 0.3, appearance: String? = nil, shadow: Bool = true, border: Bool = true, forceBlur: Bool = false, customTint: Bool = false) {
        self.radius = radius
        self.tint = tint
        self.tintAlpha = tintAlpha
        self.appearance = appearance
        self.shadow = shadow
        self.border = border
        self.forceBlur = forceBlur
        self.customTint = customTint
    }
}

public struct LoomGlassTransition {
    public var duration: Double
    public var timingFunction: CAMediaTimingFunction
}

public enum LoomHostedGlassLayout {
    case standalone
    case grouped
    case deferred
}

public protocol LoomHostedGlass: AnyObject {
    var view: LoomPlatformView { get }
    func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?)
    func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?, layout: LoomHostedGlassLayout)
}

public extension LoomHostedGlass {
    func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?, layout: LoomHostedGlassLayout) {
        update(spec, size: size, transition: transition)
    }
}

public typealias LoomGlassFactory = (_ spec: LoomGlassSpec) -> LoomHostedGlass?

public protocol LoomHostedGlassGroup: AnyObject {
    var view: LoomPlatformView { get }
    func add(_ glass: LoomHostedGlass)
    func remove(_ glass: LoomHostedGlass)
    func setOrder(_ glasses: [LoomHostedGlass]) -> Bool
    func place(_ glass: LoomHostedGlass, frame: CGRect, transition: LoomGlassTransition?) -> [CALayer]
    func press(_ glass: LoomHostedGlass, transform: CATransform3D, spring: LoomSpring?)
    func layout(size: CGSize)
}

public typealias LoomGlassGroupFactory = (_ spacing: CGFloat) -> LoomHostedGlassGroup?
