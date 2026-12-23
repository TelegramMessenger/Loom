import AppKit

public struct LoomSpring: Equatable {
    public let mass: CGFloat
    public let stiffness: CGFloat
    public let damping: CGFloat

    public init(mass: CGFloat, stiffness: CGFloat, damping: CGFloat) {
        self.mass = mass
        self.stiffness = stiffness
        self.damping = damping
    }
}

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

    public init(duration: Double, timingFunction: CAMediaTimingFunction) {
        self.duration = duration
        self.timingFunction = timingFunction
    }
}

public enum LoomHostedGlassLayout {
    case standalone
    case grouped
    case deferred
}

public protocol LoomHostedGlass: AnyObject {
    var providesHost: Bool { get }
    var view: NSView { get }
    func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?)
    func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?, layout: LoomHostedGlassLayout)
}

public extension LoomHostedGlass {
    var providesHost: Bool { false }

    func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?, layout: LoomHostedGlassLayout) {
        update(spec, size: size, transition: transition)
    }
}

public typealias LoomGlassFactory = (_ spec: LoomGlassSpec) -> LoomHostedGlass?

public protocol LoomHostedGlassGroup: AnyObject {
    var view: NSView { get }
    func add(_ glass: LoomHostedGlass)
    func remove(_ glass: LoomHostedGlass)
    func setOrder(_ glasses: [LoomHostedGlass]) -> Bool
    func place(_ glass: LoomHostedGlass, frame: CGRect, transition: LoomGlassTransition?) -> [CALayer]
    func press(_ glass: LoomHostedGlass, transform: CATransform3D, spring: LoomSpring?)
    func layout(size: CGSize)
}

public typealias LoomGlassGroupFactory = (_ spacing: CGFloat) -> LoomHostedGlassGroup?

public struct System {
    private static let lock = NSLock()
    private static var storedScale: CGFloat = 2.0

    public static func updateScaleFactor(_ value: CGFloat) {
        lock.lock()
        storedScale = value
        lock.unlock()
    }

    public static var backingScale: CGFloat {
        lock.lock()
        defer { lock.unlock() }
        return storedScale
    }

    public static var pixel: CGFloat { 1 / backingScale }
    package static var secondaryLabelColor: CGColor { NSColor.secondaryLabelColor.cgColor }

    public static var isScrollInverted: Bool {
        UserDefaults.standard.object(forKey: "com.apple.swipescrolldirection") as? Bool ?? true
    }

    public static var supportsTransparentFontDrawing: Bool {
        if #available(macOS 10.15, *) { return true }
        return backingScale > 1
    }
}
