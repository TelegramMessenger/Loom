import AppKit
import LoomCore
import LoomCoreAnimationCA
import LoomGeometry

public protocol LoomInteractionSnapshotSource: AnyObject {
    var interactionSnapshot: CGImage? { get }
}

public final class LoomInteractionView: NSView, LoomInteractionProxy {
    weak var host: LoomView?
    let elementId: String
    var capturesSnapshot = true

    init(host: LoomView, elementId: String) {
        self.host = host
        self.elementId = elementId
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var isFlipped: Bool { true }

    public override var isHidden: Bool {
        didSet { if isHidden != oldValue { syncHold() } }
    }

    public override func makeBackingLayer() -> CALayer {
        let layer = LoomInteractionLayer()
        layer.onOpacity = { [weak self] in self?.syncHold() }
        return layer
    }

    private(set) var isHeld = false

    private func syncHold() {
        let hold = LoomInteractionRules.isHeld(isHidden: isHidden, opacity: layer?.opacity)
        guard hold != isHeld, let host else { return }
        isHeld = hold
        host.holdInteraction(hold, id: elementId)
    }

    func place(_ frame: CGRect, cornerRadius: CGFloat) {
        if self.frame != frame { self.frame = frame }
        if layer?.cornerRadius != cornerRadius { layer?.cornerRadius = cornerRadius }
    }

    func detach() {
        host = nil
        removeFromSuperview()
    }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    public override func accessibilityIsIgnored() -> Bool { true }

    public var elementSnapshot: CGImage? {
        capturesSnapshot ? host?.snapshot(id: elementId) : nil
    }

    public override func copy() -> Any {
        let view = NSView(frame: bounds)
        view.wantsLayer = true
        view.layer?.contents = elementSnapshot
        view.layer?.contentsGravity = .resize
        view.layer?.masksToBounds = true
        if let host = host, let e = host.element(id: elementId), let layer = e.renderObject as? CALayer {
            view.layer?.cornerRadius = layer.cornerRadius
        }
        return view
    }
}

final class LoomInteractionLayer: CALayer {
    var onOpacity: (() -> Void)?

    override var opacity: Float {
        didSet { if opacity != oldValue { onOpacity?() } }
    }
}

public extension LoomView {
    func interactionView(id: String) -> NSView? {
        interactionView(id: id, capturesSnapshot: true)
    }

    func interactionView(id: String, capturesSnapshot: Bool) -> NSView? {
        interactionProxy(id: id, capturesSnapshot: capturesSnapshot)
    }

    func setInteractionHidden(_ hidden: Bool, id: String) {
        if hidden { holdInteraction(true, id: id) } else { releaseInteraction(id: id) }
    }

    func snapshot(id: String) -> CGImage? {
        guard let e = element(id: id) else { return nil }
        if let source = (e.renderObject as? LoomLayer)?.hosted as? LoomInteractionSnapshotSource {
            return source.interactionSnapshot
        }
        if let layer = e.renderObject as? CALayer, layer.sublayers?.isEmpty ?? true, let contents = layer.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID {
            return (contents as! CGImage)
        }
        let frame = rect(of: e)
        let scale = window?.loomRasterScale ?? 2
        guard let (width, height) = LoomInteractionRules.pixels(frame.size, scale: scale), let root = layer else { return nil }
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: LoomBitmap.rowBytes(width), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: 0, y: frame.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -frame.minX, y: -frame.minY)
        let hiddenLayer = e.renderObject as? CALayer
        let wasHidden = hiddenLayer?.isHidden ?? false
        if wasHidden { hiddenLayer?.isHidden = false }
        root.render(in: ctx)
        if wasHidden { hiddenLayer?.isHidden = true }
        return ctx.makeImage()
    }
}

extension LoomView: LoomInteractionHost {
    var interactionRoot: Element { runtime.root }
    var interactionBounds: CGRect { bounds }

    func interactionElement(_ id: String) -> Element? { element(id: id) }
    func interactionFrame(_ element: Element) -> CGRect { rect(of: element) }
    func interactionRadius(_ element: Element) -> CGFloat { (element.renderObject as? CALayer)?.cornerRadius ?? 0 }
    func makeInteractionProxy(_ id: String) -> LoomInteractionView { LoomInteractionView(host: self, elementId: id) }
    func interactionDidChange() { invalidateRenderedText() }

    func attachInteractionProxy(_ proxy: LoomInteractionView) {
        if proxy.superview !== self { addSubview(proxy, positioned: .below, relativeTo: nil) }
    }

    func concealElement(_ element: Element, _ hidden: Bool) {
        guard let layer = element.renderObject as? CALayer, layer.isHidden != hidden else { return }
        LoomLayerTransaction.still { layer.isHidden = hidden }
    }
}

typealias LoomPressedGlass = GlassPressEntry<Element, CALayer, CATransform3D, NSView>

extension LoomView {
    func followGlassPress(_ glass: Element, press: CATransform3D?, spring: LoomSpring?) {
        guard let change = LoomPressedGlass.update(&pressedGlass, element: glass, layer: glass.renderObject as? CALayer, press: press, collect: { entry in
            for e in renderer.controls.values where LoomView.isInside(e, glass) {
                if let view = nativeView(for: e) { entry.views.insert(view) }
            }
        }) else { return }
        for view in change.views { followPress(view.layer, fallback: view.superview?.layer, change.entry, spring: spring) }
    }

    func dropReleasedGlass() {
        for (key, entry) in pressedGlass where entry.released {
            pressedGlass[key] = nil
            for view in entry.views.live { followPress(view.layer, fallback: nil, nil, spring: nil) }
        }
    }
}

extension LoomHostedSubviewPressModel.Change {
    func animate(in view: LoomView, key: String) {
        let center = view.convertToLayer(CGPoint(x: region.rect.midX, y: region.rect.midY))
        for subview in view.subviews where region.rect.contains(subview.frame) {
            guard let layer = subview.layer else { continue }
            let target = CATransform3D(region.transform(center: center, anchor: layer.position))
            let spring = LoomView.pressSpring(keyPath: "transform", on: pressed)
            let values = GlassPressDispatchPolicy.endpoints(pressed: pressed, identity: CATransform3DIdentity, target: target)
            spring.fromValue = NSValue(caTransform3D: values.from)
            spring.toValue = NSValue(caTransform3D: values.to)
            layer.add(spring, forKey: key)
        }
    }
}

extension LoomView {
    public func hostedGlassView(id: String) -> NSView? {
        guard let e = element(id: id), let l = e.renderObject as? LoomLayer else { return nil }
        return l.surface?.hostedGlass?.glass.view
    }
}
