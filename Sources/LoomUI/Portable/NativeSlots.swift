import Foundation
import LoomCore

#if LOOM_PORTABLE
public typealias LoomSlotViewProvider = AnyObject
public typealias LoomSlotHostProvider = AnyObject
public typealias LoomSlotResponderProvider = AnyObject
#endif

public protocol LoomNativeControl: LoomControlPlacement, LoomSlotViewProvider {
    var mountHost: LoomHost { get }
    func update(_ element: Element, theme: LoomTheme, animated: Bool)
}

public protocol LoomNativeTextInput: LoomNativeControl, LoomSlotResponderProvider {
    var onSubmit: ((String) -> Void)? { get set }
    func shake()
    func shake(silent: Bool)
}

public extension LoomNativeTextInput {
    func shake(silent: Bool) { shake() }
}

public protocol LoomSecretInput: LoomNativeTextInput, LoomSecretHolder {}

public protocol LoomHostProvider: LoomNativeControl, LoomSlotHostProvider {
    var nativeHost: LoomHost { get }
}

public extension LoomHostProvider {
    var mountHost: LoomHost { nativeHost }
}

public protocol LoomMediaPlaybackControl: LoomNativeControl {
    var onPlaybackEvent: ((Value) -> Void)? { get set }
}

public protocol LoomNativePlaybackControl: LoomNativeControl {
    func setPlayable(_ playable: Bool)
    var playsInBackgroundWindow: Bool { get }
}

public extension LoomNativePlaybackControl {
    var playsInBackgroundWindow: Bool { false }
}

public protocol LoomNativeMotionControl: LoomNativeControl {
    var appearanceSpringPivot: CGPoint? { get }
    func move(to frame: CGRect, curve: LoomCurve?)
}

public extension LoomNativeMotionControl {
    var appearanceSpringPivot: CGPoint? { nil }
}

public protocol LoomNativeSlot: LoomNativeMotionControl {}

public extension LoomNativeSlot {
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        applySlot(element)
    }

#if LOOM_PORTABLE
    func applySlot(_ element: Element) { LoomSlotSurface.apply(element, to: mountHost) }

    func move(to frame: CGRect, curve: LoomCurve?) {
        guard let view = mountHost.hostView else { return mountHost.frame = frame }
        view.place(in: frame, curve)
    }
#endif
}

public final class LoomViewSlot: LoomNativeSlot {
    public var hitPolicy: LoomNativeHitPolicy = .view
    public var onUpdate: ((Element) -> Void)?
    public let nativeHost: LoomHost
    public let owner: AnyObject?
    public var mountHost: LoomHost { nativeHost }

    public init(_ view: LoomHost, owner: AnyObject? = nil) {
        self.owner = owner
        nativeHost = view
    }

    public func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        applySlot(element)
        onUpdate?(element)
    }
}

public protocol LoomHostFramedControl: LoomNativeControl {
    func slotChanged(_ frame: CGRect)
}

public extension LoomHostFramedControl {
    func slotChanged(_ frame: CGRect) {}
}

public typealias LoomNativeControlFactory = (_ element: Element, _ changed: @escaping (Value) -> Void) -> LoomNativeControl?

public struct LoomNativePreview {
    public var frame: CGRect
    public var image: LoomPixelImage?

    public init(frame: CGRect, image: LoomPixelImage?) {
        self.frame = frame
        self.image = image
    }
}

public typealias LoomNativeControlPreview = (_ element: Element, _ size: CGSize, _ scale: CGFloat) -> LoomNativePreview?

open class LoomHostedControl: LoomHostProvider {
    public var nativeHost: LoomHost
    public let followsAncestorOpacity: Bool, followsAncestorMotion: Bool, followsAncestorTransforms: Bool
    private let keepsSize: Bool
    private let apply: ((Element) -> Void)?

    public init(_ view: LoomHost, opacity: Bool = false, motion: Bool = false, transforms: Bool = false, keepsSize: Bool = false, apply: ((Element) -> Void)? = nil) {
        (nativeHost, followsAncestorOpacity, followsAncestorMotion, followsAncestorTransforms) = (view, opacity, motion, transforms)
        (self.keepsSize, self.apply) = (keepsSize, apply)
    }

    open var hitPolicy: LoomNativeHitPolicy { .view }
    open func frame(for rect: CGRect) -> CGRect { keepsSize ? CGRect(origin: rect.origin, size: nativeHost.frame.size) : rect }
    open func update(_ element: Element, theme: LoomTheme, animated: Bool) { apply?(element) }
}

public class LoomNativeContainer: LoomNativeMotionControl {
    public let control: LoomNativeControl
    let container: LoomNativeContainerView

    public static func wrapping(_ control: LoomNativeControl) -> LoomNativeContainer {
        control is LoomNativePlaybackControl ? LoomNativePlaybackContainer(control) : LoomNativeContainer(control)
    }

    fileprivate init(_ control: LoomNativeControl) {
        self.control = control
        container = Self.makeContainer(control)
    }

    public var view: LoomPlatformView { container }
    public var mountHost: LoomHost { container }
    public var hitPolicy: LoomNativeHitPolicy { control.hitPolicy }
    public var followsAncestorOpacity: Bool { control.followsAncestorOpacity }
    public var followsAncestorMotion: Bool { control.followsAncestorMotion }
    public var clipsToScrollViewport: Bool { control.clipsToScrollViewport }
    public func frame(for rect: CGRect) -> CGRect { control.frame(for: rect) }

    public func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        control.update(element, theme: theme, animated: animated)
        let style = element.style
        container.setMirror(LoomNativeContainerPlan.mirrorScale(scaleX: style.scaleX, scaleY: style.scaleY))
        let corners = LoomCornerGeometry(style.corners, fallback: style.cornerRadius)
        let largest = corners.map { max($0.topLeading, $0.topTrailing, $0.bottomLeading, $0.bottomTrailing) }
        let radius = LoomNativeContainerPlan.resolvedCornerRadius(maxCornerRadius: largest, fallback: style.cornerRadius)
        applyCorners(style, radius: radius, animated: animated)
    }
}

final class LoomNativePlaybackContainer: LoomNativeContainer, LoomNativePlaybackControl {
    var playsInBackgroundWindow: Bool { (control as? LoomNativePlaybackControl)?.playsInBackgroundWindow ?? false }
    func setPlayable(_ playable: Bool) { (control as? LoomNativePlaybackControl)?.setPlayable(playable) }
}
