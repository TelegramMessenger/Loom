@_exported import LoomGlassHosting
import AppKit
import LoomCore

public protocol LoomNativeControl: AnyObject {
    var view: NSView { get }
    func update(_ element: Element, theme: LoomTheme, animated: Bool)
    func frame(for rect: CGRect) -> CGRect
    var followsAncestorOpacity: Bool { get }
    var followsAncestorMotion: Bool { get }
    var followsAncestorTransforms: Bool { get }
    var hitPolicy: LoomNativeHitPolicy { get }
    var drawsOutsideFrame: Bool { get }
    var clipsToScrollViewport: Bool { get }
}

public extension LoomNativeControl {
    func frame(for rect: CGRect) -> CGRect { rect }
    var followsAncestorOpacity: Bool { false }
    var followsAncestorMotion: Bool { false }
    var followsAncestorTransforms: Bool { false }
    var hitPolicy: LoomNativeHitPolicy { .view }
    var drawsOutsideFrame: Bool { false }
    var clipsToScrollViewport: Bool { false }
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

private final class LoomSlotMask: CAGradientLayer {}

public extension LoomNativeSlot {
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        applySlot(element)
    }

    func applySlot(_ element: Element) {
        guard let layer = view.layer else { return }
        let style = element.style
        let corners = LoomCornerRadii(style.corners, fallback: style.cornerRadius)
        let radius = corners.map { max($0.topLeading, $0.topTrailing, $0.bottomLeading, $0.bottomTrailing) } ?? style.cornerRadius
        let selected = corners?.maskedCorners ?? LoomCornerRadii.all
        if layer.maskedCorners != selected { layer.maskedCorners = selected }
        if layer.cornerRadius != radius { layer.cornerRadius = radius }
        if layer.masksToBounds != (radius > 0) { layer.masksToBounds = radius > 0 }
        layer.loomContinuousCorners = corners?.continuous ?? false
        guard let content = view.subviews.first?.layer else { return }
        guard case let .record(mask) = style.mask, let stops = mask["verticalFade"]?.asList, stops.count == 2,
              let top = stops[0].asFiniteDouble, let bottom = stops[1].asFiniteDouble else {
            if content.mask is LoomSlotMask { content.mask = nil }
            return
        }
        let start = max(0, min(1, top))
        let end = max(start, min(1, bottom))
        let locations: [NSNumber] = [0, NSNumber(value: Float(start)), NSNumber(value: Float(end)), 1]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let gradient: LoomSlotMask
        if let current = content.mask as? LoomSlotMask {
            gradient = current
        } else {
            gradient = LoomSlotMask()
            let clear = CGColor(gray: 0, alpha: 0)
            let opaque = CGColor(gray: 0, alpha: 1)
            gradient.colors = [clear, opaque, opaque, clear]
            content.mask = gradient
        }
        let frame = CGRect(origin: .zero, size: content.bounds.size)
        if gradient.frame != frame { gradient.frame = frame }
        guard gradient.locations != locations else { return }
        if let duration = mask["duration"]?.asFiniteDouble, duration > 0,
           let from = gradient.presentation()?.locations ?? gradient.locations {
            let curve = LoomCurve(kind: .timing(mask["curve"]?.asString ?? "linear"), duration: duration, delay: 0)
            gradient.add(curve.animation(keyPath: "locations", from: from, to: locations), forKey: "locations")
        }
        gradient.locations = locations
    }

    func move(to frame: CGRect, curve: LoomCurve?) {
        guard let curve, curve.duration > 0, let layer = view.layer else {
            view.frame = frame
            return
        }
        LoomCurve.update(layer, properties: [.position, .bounds], curve: curve) { view.frame = frame }
    }
}

public final class LoomViewSlot: LoomNativeSlot {
    public var hitPolicy: LoomNativeHitPolicy = .view
    public var onUpdate: ((Element) -> Void)?

    public func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        applySlot(element)
        onUpdate?(element)
    }

    public let view: NSView

    public let owner: AnyObject?

    public init(_ view: NSView, owner: AnyObject? = nil) {
        self.owner = owner
        self.view = view
    }
}

public protocol LoomHostFramedControl: LoomNativeControl {
    func slotChanged(_ frame: CGRect)
}

public extension LoomHostFramedControl {
    func slotChanged(_ frame: CGRect) {}
}

public protocol LoomNativeTextInput: LoomNativeControl {
    var responder: NSResponder? { get }
    var onSubmit: ((String) -> Void)? { get set }
    func shake()
    func shake(silent: Bool)
}

public extension LoomNativeTextInput {
    func shake(silent: Bool) { shake() }
}

public typealias LoomNativeControlFactory = (_ element: Element, _ changed: @escaping (Value) -> Void) -> LoomNativeControl?
public typealias LoomNativeControlMeasure = (_ element: Element, _ maxWidth: CGFloat) -> CGSize?

public struct LoomNativePreview {
    public var frame: CGRect
    public var image: CGImage?

    public init(frame: CGRect, image: CGImage?) {
        self.frame = frame
        self.image = image
    }
}

public typealias LoomNativeControlPreview = (_ element: Element, _ size: CGSize, _ scale: CGFloat) -> LoomNativePreview?

extension NSTextField: LoomSecretTextHost {}

public enum LoomTextContentType {
    public static func apply(_ name: String, to field: NSTextField) {
        guard #available(macOS 11.0, *) else { return }
        let type: NSTextContentType?
        switch name {
        case "username": type = .username
        case "password": type = .password
        case "oneTimeCode": type = .oneTimeCode
        default: type = nil
        }
        if field.contentType != type { field.contentType = type }
    }
}

enum LoomSecureField {
    static func configure(_ field: NSTextField, secure: Bool) {
        let value = field.stringValue
        let enabled = field.isEnabled
        let cell: NSTextFieldCell = secure ? NSSecureTextFieldCell(textCell: value) : NSTextFieldCell(textCell: value)
        cell.isEditable = true
        cell.isSelectable = true
        cell.isEnabled = enabled
        cell.isBordered = false
        cell.drawsBackground = false
        cell.focusRingType = .none
        cell.usesSingleLineMode = true
        cell.isScrollable = true
        field.cell = cell
        if field is NSSecureTextField { field.setAccessibilitySubrole(.secureTextField) }
    }
}

extension LoomView {
    var ownHit: NSView { self }
    var isHosted: Bool { superview != nil }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hostHitTest else { return routedHit(point) }
        return hostHitTest(point) { routedHit(point) }
    }

    private func routedHit(_ point: NSPoint) -> NSView? {
        routeHit(at: convert(point, from: superview), overflowing: { overflowingChildHit(point) }, native: { resolveNativeHit(super.hitTest(point), point: point, root: self, rootHit: self) })
    }

    private func overflowingChildHit(_ point: NSPoint) -> NSView? {
        guard !childDocuments.isEmpty else { return nil }
        for control in natives.values {
            guard let control = control as? LoomChildDocumentControl, control.drawsOutsideFrame, control.hitPolicy != .none else { continue }
            let child = control.child
            guard let host = child.superview, !child.isHiddenOrHasHiddenAncestor else { continue }
            let inHost = host.convert(point, from: superview)
            guard !child.frame.contains(inHost) else { continue }
            let local = child.convert(inHost, from: host)
            for sub in child.subviews.reversed() where !sub.isHidden {
                if let hit = sub.hitTest(local) { return hit }
            }
            if control.hitPolicy == .view, child.interactiveElement(at: local) != nil { return child }
        }
        return nil
    }

    func resolveNativeHit(_ hit: NSView?, point: NSPoint, root: NSView, rootHit: NSView?) -> NSView? {
        guard let hit, hit !== root, !natives.isEmpty else { return hit }
        let outer = root.superview, clippedAt = root === self && !clipOwners.isEmpty ? convert(point, from: superview) : nil
        func place(in view: NSView) -> NSPoint { view.convert(point, from: outer) }
        return LoomNativeHitWalk<NSView>(
            root: root, rootHit: rootHit, owner: self,
            parent: { $0.superview },
            children: { $0.subviews },
            passes: { view, isHitItself in
                self.natives.first { $0.value.view === view }.map { self.passesHits($0.key, $0.value.hitPolicy, isHitItself: isHitItself, clippedAt: clippedAt) }
            },
            hit: { $0.hitTest(place(in: $1)) },
            raisedHit: { view in
                guard let raised = view as? LoomRaisedView, let owner = raised.owner, !raised.isHidden else { return nil }
                return owner.renderer.raisedHit(place(in: raised), in: raised.content) ? owner : nil
            }
        ).resolve(hit)
    }
}
