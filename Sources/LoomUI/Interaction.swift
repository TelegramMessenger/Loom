import LoomPlatform
import LoomCore

public final class LoomInteractionView: LoomPlatformView {
    weak var host: LoomView?
    let elementId: String

    init(host: LoomView, elementId: String) {
        self.host = host
        self.elementId = elementId
        super.init(frame: .zero)
        prepare()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    #if os(Windows)
    public override func makeBackingLayer() -> LoomCALayer {
        let layer = LoomInteractionLayer()
        layer.onOpacity = { [weak self] in self?.syncHold() }
        return layer
    }

    public override func hitTest(_ point: CGPoint) -> LoomPlatformView? { nil }

    func prepare() {}
    #endif

    public override var isHidden: Bool {
        didSet { if isHidden != oldValue { syncHold() } }
    }

    fileprivate private(set) var isHeld = false

    func syncHold() {
        let hold = isHidden || (layer?.opacity ?? 1) == 0
        guard hold != isHeld, let host else { return }
        isHeld = hold
        host.setInteractionHeld(hold, id: elementId)
    }

    public var elementSnapshot: LoomCGImage? {
        host?.snapshot(id: elementId)
    }

    public override func copy() -> Any {
        let view = LoomPlatformView(frame: bounds)
        view.wantsLayer = true
        view.layer?.contents = elementSnapshot
        view.layer?.contentsGravity = .resize
        view.layer?.masksToBounds = true
        if let host = host, let e = host.element(id: elementId), let layer = e.renderObject as? LoomCALayer {
            view.layer?.cornerRadius = layer.cornerRadius
        }
        return view
    }
}

final class LoomInteractionLayer: LoomCALayer {
    var onOpacity: (() -> Void)?

    override var opacity: Float {
        didSet { if opacity != oldValue { onOpacity?() } }
    }
}

public extension LoomView {
    func interactionView(id: String) -> LoomPlatformView? {
        guard let e = element(id: id) else {
            dropInteractionProxy(id: id)
            return nil
        }
        let frame = rect(of: e)
        guard frame.width > 0, frame.height > 0, frame.intersects(bounds) else {
            dropInteractionProxy(id: id)
            return nil
        }
        let proxy: LoomInteractionView
        if let current = interactionProxies[id] {
            proxy = current
        } else {
            pruneDetachedInteractionProxies()
            proxy = LoomInteractionView(host: self, elementId: id)
            interactionProxies[id] = proxy
        }
        if proxy.frame != frame { proxy.frame = frame }
        let cornerRadius = (e.renderObject as? LoomCALayer)?.cornerRadius ?? 0
        if proxy.layer?.cornerRadius != cornerRadius { proxy.layer?.cornerRadius = cornerRadius }
        if proxy.superview !== self { addSubview(proxy, positioned: .below, relativeTo: nil) }
        return proxy
    }

    internal func dropInteractionProxy(id: String) {
        guard let proxy = interactionProxies[id], !proxy.isHeld, !interactionHidden.contains(id) else { return }
        proxy.host = nil
        proxy.removeFromSuperview()
        interactionProxies[id] = nil
    }

    internal func pruneDetachedInteractionProxies() {
        guard !interactionProxies.isEmpty else { return }
        var live: Set<String> = []
        func visit(_ e: Element) {
            let id = e.style.id
            if !id.isEmpty, interactionProxies[id] != nil { live.insert(id) }
            for c in e.children where e.hostsChosenAlternative(c) { visit(c) }
        }
        visit(runtime.root)
        for id in Array(interactionProxies.keys) where !live.contains(id) { dropInteractionProxy(id: id) }
    }

    func setInteractionHidden(_ hidden: Bool, id: String) {
        invalidateRenderedText()
        var ids: Set<String> = []
        swap(&ids, &interactionHidden)
        if hidden { ids.insert(id) } else { ids.remove(id) }
        swap(&ids, &interactionHidden)
        if !hidden, let proxy = interactionProxies[id] {
            proxy.host = nil
            proxy.removeFromSuperview()
            interactionProxies[id] = nil
        }
        guard let layer = element(id: id)?.renderObject as? LoomCALayer, layer.isHidden != hidden else { return }
        LoomCATransaction.begin()
        LoomCATransaction.setDisableActions(true)
        layer.isHidden = hidden
        LoomCATransaction.commit()
    }

    internal func setInteractionHeld(_ held: Bool, id: String) {
        invalidateRenderedText()
        var ids: Set<String> = []
        swap(&ids, &interactionHidden)
        if held { ids.insert(id) } else { ids.remove(id) }
        swap(&ids, &interactionHidden)
        guard let layer = element(id: id)?.renderObject as? LoomCALayer, layer.isHidden != held else { return }
        LoomCATransaction.begin()
        LoomCATransaction.setDisableActions(true)
        layer.isHidden = held
        LoomCATransaction.commit()
    }

    func snapshot(id: String) -> LoomCGImage? {
        guard let e = element(id: id) else { return nil }
        if let layer = e.renderObject as? LoomCALayer, layer.sublayers?.isEmpty ?? true, let image = LoomCGImageValue(layer.contents) {
            return image
        }
        let frame = rect(of: e)
        guard frame.width > 0, frame.height > 0, let root = layer else { return nil }
        let scale = window?.backingScaleFactor ?? 2
        let width = Int((frame.width * scale).rounded(.up)), height = Int((frame.height * scale).rounded(.up))
        guard let ctx = LoomCGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: LoomBitmap.rowBytes(width), space: LoomCGColorSpaceCreateDeviceRGB(), bitmapInfo: LoomCGImageAlphaInfo.premultipliedFirst.rawValue | LoomCGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: 0, y: frame.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -frame.minX, y: -frame.minY)
        let hiddenLayer = e.renderObject as? LoomCALayer
        let wasHidden = hiddenLayer?.isHidden ?? false
        if wasHidden { hiddenLayer?.isHidden = false }
        root.render(in: ctx)
        if wasHidden { hiddenLayer?.isHidden = true }
        return ctx.makeImage()
    }

    internal func applyInteractionHidden() {
        for id in interactionHidden {
            guard let layer = element(id: id)?.renderObject as? LoomCALayer, !layer.isHidden else { continue }
            layer.isHidden = true
        }
    }
}
