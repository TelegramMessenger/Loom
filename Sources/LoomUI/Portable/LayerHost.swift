import Foundation
import LoomCore
#if !LOOM_PORTABLE
import LoomCoreAnimationCA
import QuartzCore
#endif

public final class LoomLayerHostRootLayer: LoomPlatformLayer {
    public internal(set) weak var host: LoomLayerHost?
    var foregroundPlane: LoomPlatformLayer?

    public override func layoutSublayers() {
        super.layoutSublayers()
        host?.rootLayerDidLayout()
    }

    #if LOOM_PORTABLE
    public override func hierarchyDidChange() {
        super.hierarchyDidChange()
        host?.view.syncHostedLayers()
    }
    #endif
}

open class LoomDocumentLayer: LoomPlatformLayer {
    public var host: LoomLayerHost? {
        didSet {
            guard host !== oldValue else { return }
            oldValue?.layer.removeFromSuperlayer()
            guard let host else { return }
            host.scale = contentsScale
            addSublayer(host.layer)
        }
    }

    open override var contentsScale: CGFloat { didSet { host?.scale = contentsScale } }

    #if !LOOM_PORTABLE
    public override func display() {}
    public override func draw(in context: CGContext) { if let host { LoomLayerSnapshot.render(host, in: context) } }
    public override class func defaultAction(forKey event: String) -> CAAction? { NSNull() }
    #endif
}

public final class LoomLayerHost {
    public let layer = LoomLayerHostRootLayer()
    public var onEmit: ((String, [Value]) -> Void)?
    public var onUpdate: (() -> Void)?
    public var onIntrinsicSizeChange: ((CGSize) -> Void)?
    public var sizesToFit = false { didSet { if sizesToFit != oldValue { refresh() } } }
    public var fittingWidth: CGFloat? { didSet { if fittingWidth != oldValue { refresh() } } }
    public var backgroundToken: String? { didSet { applyBackgroundToken() } }
    public var playsMedia = false { didSet { if playsMedia != oldValue { syncPlaysMedia() } } }
    public var structuralAnimation: Double = 0 { didSet { syncStructuralAnimation() } }
    weak var foregroundSlot: LoomLayerHostSlot?
    weak var contentSlot: LoomLayerHostSlot?
    let state: LoomLayerHostState

    private init(document: Document, context: LoomUIContext?, theme: LoomTheme, environment: LoomEnvironment?, libraries: LoomLibraries,
                 initialState: [String: Value], size: CGSize, images: LoomImageSource?, layers: LoomHostedLayerFactory?, trust: LoomTrust,
                 scale: CGFloat?, startsSources: Bool, rendersInitially: Bool, hostTextRegistry: LoomHostText?) {
        state = LoomLayerHostState(document: document, context: context, theme: theme, environment: environment, libraries: libraries,
                                   initialState: initialState, size: size, images: images, layers: layers, trust: trust, scale: scale,
                                   hostTextRegistry: hostTextRegistry)
        layer.host = self
        layer.anchorPoint = .zero
        layer.bounds = CGRect(origin: .zero, size: size)
        attach(document: document, scale: scale)
        if startsSources { startSources() }
        if rendersInitially { updateNow() }
    }

    public convenience init(document: Document, theme: LoomTheme = .light, environment: LoomEnvironment? = nil, initialState: [String: Value] = [:],
                            size: CGSize = .zero, libraries: LoomLibraries = .standard, images: LoomImageSource? = nil, layers: LoomHostedLayerFactory? = nil,
                            trust: LoomTrust = .untrusted, scale: CGFloat? = nil, startsSources: Bool = true, rendersInitially: Bool = true,
                            hostTextRegistry: LoomHostText? = nil) {
        self.init(document: document, context: nil, theme: theme, environment: environment, libraries: libraries, initialState: initialState,
                  size: size, images: images, layers: layers, trust: trust, scale: scale, startsSources: startsSources,
                  rendersInitially: rendersInitially, hostTextRegistry: hostTextRegistry)
    }

    public convenience init(document: Document, context: LoomUIContext, initialState: [String: Value] = [:], size: CGSize = .zero,
                            images: LoomImageSource? = nil, layers: LoomHostedLayerFactory? = nil, trust: LoomTrust = .untrusted, scale: CGFloat? = nil,
                            startsSources: Bool = true, rendersInitially: Bool = true, hostTextRegistry: LoomHostText? = nil) {
        self.init(document: document, context: context, theme: context.theme, environment: ContextEnvironment(context), libraries: context.libraries,
                  initialState: initialState, size: size, images: images, layers: layers, trust: trust, scale: scale,
                  startsSources: startsSources, rendersInitially: rendersInitially, hostTextRegistry: hostTextRegistry)
    }

    deinit { teardown() }

    public var foreground: LoomPlatformLayer {
        if let plane = layer.foregroundPlane { return plane }
        let plane = LoomPlaneLayer.make()
        plane.anchorPoint = .zero
        layer.foregroundPlane = plane
        configureForeground(plane)
        return plane
    }

    public var size: CGSize {
        get { layer.bounds.size }
        set {
            guard layer.bounds.size != newValue else { return }
            LoomLayerTransaction.still { layer.bounds = CGRect(origin: .zero, size: newValue) }
            sizeDidChange()
        }
    }

    public func startSources() { runtime.activateSources() }
    public func publish(_ name: String, _ value: Value) { runtime.publish(name, value) }
    public func set(_ name: String, _ value: Value) { runtime.set(name, value) }
    public func value(of name: String) -> Value? { runtime.value(of: name) }

    @discardableResult
    public func handle(_ name: String, _ arguments: [Value] = []) -> Bool { runtime.handle(name, arguments) }

    public func fittingSize(for proposal: CGSize = CGSize(width: CGFloat.infinity, height: .infinity)) -> CGSize {
        if needsFittingUpdate { updateNow() }
        return LoomHostedDocumentCycle.fitted(layoutEngine.size(runtime.root, proposal))
    }
}
