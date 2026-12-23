import AppKit
import LoomCore
import LoomNavigation
@_exported import struct LoomNavigation.LoomSwipeTracker

public extension LoomLayerSlot {
    convenience init(_ control: LoomNativeControl, flipped: Bool = true) {
        self.init(content: control.view, flipped: flipped, interactive: control.hitPolicy != .none)
    }
}

public class LoomNativeContainer: LoomNativeMotionControl {
    public let control: LoomNativeControl
    private let slot: LoomLayerSlot
    private var container: LoomNativeContainerView { slot.slotView }

    public static func wrapping(_ control: LoomNativeControl) -> LoomNativeContainer {
        control is LoomNativePlaybackControl ? LoomNativePlaybackContainer(control) : LoomNativeContainer(control)
    }

    fileprivate init(_ control: LoomNativeControl) {
        self.control = control
        slot = LoomLayerSlot(control)
    }

    public var view: NSView { container }
    public var hitPolicy: LoomNativeHitPolicy { control.hitPolicy }
    public var followsAncestorOpacity: Bool { control.followsAncestorOpacity }
    public var followsAncestorMotion: Bool { control.followsAncestorMotion }
    public var clipsToScrollViewport: Bool { control.clipsToScrollViewport }
    public func frame(for rect: CGRect) -> CGRect { control.frame(for: rect) }

    public func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        control.update(element, theme: theme, animated: animated)
        let style = element.style
        container.setMirror(CGPoint(x: style.scaleX < 0 ? -1 : 1, y: style.scaleY < 0 ? -1 : 1))
        round(style, animated: animated)
    }

    public func move(to frame: CGRect, curve: LoomCurve?) {
        guard let layer = container.layer else {
            container.frame = frame
            return
        }
        var targets: [(CALayer, [LoomLayerProperty])] = [(layer, [.position, .bounds, .sublayerTransform])]
        if let inner = control.view.layer { targets.append((inner, [.position, .bounds])) }
        LoomCurve.update(targets, curve: curve) { container.frame = frame }
    }

    private func round(_ style: ElementStyle, animated: Bool) {
        guard let layer = container.layer else { return }
        let corners = LoomCornerRadii(style.corners, fallback: style.cornerRadius)
        let radius = corners.map { max($0.topLeading, $0.topTrailing, $0.bottomLeading, $0.bottomTrailing) } ?? style.cornerRadius
        let mask = corners?.maskedCorners ?? LoomCornerRadii.all
        if layer.maskedCorners != mask { layer.maskedCorners = mask }
        layer.loomContinuousCorners = corners?.continuous ?? false
        guard layer.cornerRadius != radius else { return }
        let from = (layer.presentation() ?? layer).cornerRadius
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.cornerRadius = radius
        CATransaction.commit()
        guard animated, style.animation > 0 else { return }
        let curve = style.animationCurve ?? LoomCurve(kind: .timing("default"), duration: style.animation, delay: 0)
        layer.add(curve.animation(keyPath: "cornerRadius", from: from, to: radius), forKey: "cornerRadius")
    }
}

final class LoomNativePlaybackContainer: LoomNativeContainer, LoomNativePlaybackControl {
    var playsInBackgroundWindow: Bool { (control as? LoomNativePlaybackControl)?.playsInBackgroundWindow ?? false }
    func setPlayable(_ playable: Bool) { (control as? LoomNativePlaybackControl)?.setPlayable(playable) }
}

public protocol LoomEventTransparentView: AnyObject {
    var isEventLess: Bool { get }
}

public struct LoomWindowBridge {
    public var inLiveSwiping: (NSWindow) -> Bool = { _ in false }
    public var navigationSwipeBlocked: (NSWindow) -> Bool = { _ in false }
    public var blocksNavigationSwipe: (NSWindow) -> Bool = { _ in false }
    public var abortSwiping: (NSWindow) -> Void = { _ in }
    public var ensureSwipeBlocker: (NSWindow, @escaping (NSWindow) -> Bool) -> Void = { _, _ in }
    public var setScrollWheelHandler: (NSWindow, AnyObject, @escaping (NSEvent) -> Bool) -> Void = { _, _, _ in }
    public var trackSwipe: (NSWindow, NSView, @escaping (NSEvent?) -> Void) -> Void = { _, _, _ in }
    public var acceptsFirstMouse: (NSWindow) -> Bool = { _ in true }
    public var removeAllHandlers: (NSWindow, AnyObject) -> Void = { _, _ in }
    public var removeObserver: (NSWindow, AnyObject) -> Void = { _, _ in }
    public var removeKeyHandler: (NSWindow, AnyObject, UInt16) -> Void = { _, _, _ in }
    public var setKeyHandler: (NSWindow, AnyObject, UInt16, HandlerPriority, NSEvent.ModifierFlags?, @escaping (NSEvent) -> KeyHandlerResult) -> Void = { _, _, _, _, _, _ in }
    public var setResponder: (NSWindow, AnyObject, HandlerPriority, @escaping () -> NSResponder?) -> Void = { _, _, _, _ in }
    public var applyResponderIfNeeded: (NSWindow) -> Void = { _ in }

    public init() {}
}

public extension LoomView {
    static var accessibilityTreeEnabled: () -> Bool = { true }
    static var readingOrder: ([Any], (items: [Any], frame: CGRect)?) -> [Any] = { items, header in (header?.items ?? []) + items }
    static var defaultBackgroundColor: () -> CGColor = { NSColor.clear.cgColor }
    static var defaultListBackgroundColor: () -> CGColor = { NSColor.clear.cgColor }
    static var windowBridge = LoomWindowBridge()
    static var isWindowLiveSwiping: (NSWindow) -> Bool { { windowBridge.inLiveSwiping($0) } }
}

public extension NSView {
    func _mouseInside() -> Bool {
        guard let window else { return false }
        let point = window.mouseLocationOutsideOfEventStream
        guard let hit = window.contentView?.hitTest(point) else { return false }
        let transparent = (hit as? LoomEventTransparentView)?.isEventLess == true
        return (transparent || hit === self || hit.isDescendant(of: self)) && NSPointInRect(convert(point, from: nil), bounds)
    }

    func onHorizontalSwipe(in window: NSWindow?, _ handler: @escaping (inout LoomSwipeTracker, Bool) -> Bool) {
        guard let window else { return }
        let bridge = LoomView.windowBridge
        bridge.ensureSwipeBlocker(window) { !$0.sheets.isEmpty || LoomMenuPresenter.isShown }
        bridge.setScrollWheelHandler(window, self) { [weak self, weak window] event in
            guard event.phase == .began, let self, let window, !bridge.inLiveSwiping(window),
                  !(self is LoomNavigationStage && bridge.navigationSwipeBlocked(window)),
                  var tracker = LoomSwipeTracker(event, inverted: System.isScrollInverted), self._mouseInside(),
                  handler(&tracker, true) else { return false }
            bridge.trackSwipe(window, self) { [weak self] event in
                guard let self else { return }
                if let event, event.type == .scrollWheel, event.phase == .changed, !self._mouseInside() { return }
                let flings = (self as? LoomNavigationStage)?.swipeBackUsesDistanceThreshold == false
                guard var next = tracker.advanced(by: event, inverted: System.isScrollInverted, width: self.bounds.width, flings: flings) else { return }
                _ = handler(&next, event != nil)
                tracker = next
            }
            return false
        }
    }
}
