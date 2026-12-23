import AppKit

public struct LoomRadialProgressProps: Equatable {
    public var kind: String
    public var progress: Double
    public var force: Bool
    public var icon: String
    public var cancelIcon: CGImage?
    public var background: CGColor?
    public var foreground: CGColor
    public var lineWidth: CGFloat
    public var twist: Bool
    public var clockwise: Bool
    public var cutout: Bool
    public var iconOffset: CGPoint
    public var badge: CGRect?
    public var imageScale: CGFloat

    public init(kind: String = "none", progress: Double = 0, force: Bool = false, icon: String = "", cancelIcon: CGImage? = nil, background: CGColor? = nil, foreground: CGColor, lineWidth: CGFloat = 2, twist: Bool = true, clockwise: Bool = true, cutout: Bool = false, iconOffset: CGPoint = .zero, badge: CGRect? = nil, imageScale: CGFloat = 2) {
        self.kind = kind
        self.progress = progress
        self.force = force
        self.icon = icon
        self.cancelIcon = cancelIcon
        self.background = background
        self.foreground = foreground
        self.lineWidth = lineWidth
        self.twist = twist
        self.clockwise = clockwise
        self.cutout = cutout
        self.iconOffset = iconOffset
        self.badge = badge
        self.imageScale = imageScale
    }
}

public final class LoomRadialProgressLayer: CALayer {
    let ring = RadialProgressLayer()

    public var images: ((String) -> CGImage?)? {
        get { ring.images }
        set { ring.images = newValue }
    }

    public weak var frameView: NSView? {
        get { ring.clockView }
        set { ring.clockView = newValue }
    }

    public override init() {
        super.init()
        actions = RadialProgressLayer.noActions
        ring.actions = RadialProgressLayer.noActions
        masksToBounds = false
        addSublayer(ring)
    }

    public override init(layer: Any) {
        super.init(layer: layer)
    }

    public required init?(coder: NSCoder) { fatalError() }

    public func update(_ props: LoomRadialProgressProps, animated: Bool) {
        let diameter = bounds.width
        let scale = max(1, contentsScale)
        if ring.frame != bounds { ring.frame = bounds }
        if ring.contentsScale != scale { ring.contentsScale = scale }
        let paint = RadialPaint(diameter: diameter, scale: scale, imageScale: props.imageScale, background: props.background, foreground: props.foreground, lineWidth: props.lineWidth, twist: props.twist, clockwise: props.clockwise, cutout: props.cutout, cancelIcon: props.cancelIcon, iconOffset: props.iconOffset, badge: props.badge)
        ring.apply(RadialState(glyph: RadialGlyph(props.kind, icon: props.icon), progress: CGFloat(max(0, min(1, props.progress))), force: props.force), glyphKey: [props.kind, props.icon], paint: paint, animated: animated)
    }

    public func frameViewMovedToWindow() {
        ring.reattachClock()
        if frameView?.window != nil { ring.reviveRotation() }
    }

    public var isAnimating: Bool { ring.isTicking }
}
