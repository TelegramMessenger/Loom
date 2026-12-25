import Foundation
import LoomCore
import LoomCoreAnimationCA

extension LoomLayerHost: LoomHitWalkHost {
    static func localPose(_ e: Element) -> LoomTransform3D? { LoomView.localPose(e) }
    static func inHitShape(_ e: Element, _ p: CGPoint) -> Bool { LoomView.inHitShape(e, p) }
}

final class LoomLayerHostState {
    let runtime: LoomRuntime
    let pipeline: LoomPipeline
    let content = LoomPlaneLayer.make()
    var renderPasses = 0
    weak var mediaVisibilityView: LoomHost?
    var appliedTheme: LoomTheme
    var requestedTheme: LoomTheme
    var tokens: LoomDocumentTokenState
    var cycle = LoomHostedDocumentCycle()

    init(document: Document, context: LoomUIContext?, theme: LoomTheme, environment: LoomEnvironment?, libraries: LoomLibraries,
         initialState: [String: Value], size: CGSize, images: LoomImageSource?, layers: LoomHostedLayerFactory?, trust: LoomTrust,
         scale: CGFloat?, hostTextRegistry: LoomHostText?) {
        requestedTheme = theme
        tokens = LoomDocumentTokenState(document: document, initialState: initialState)
        let resolvedTheme = theme.applyingDocumentTokens(document.meta, state: tokens.value)
        appliedTheme = resolvedTheme
        pipeline = LoomPipeline(document: document, theme: resolvedTheme, renderer: Renderer(theme: resolvedTheme, root: content), trust: trust, images: images, hostedLayers: layers,
                                hostTextRegistry: hostTextRegistry, fractionalFrames: false, scale: scale ?? LoomMainScreen.scale ?? 2, pagers: false)
        runtime = LoomRuntime(document: document, environment: environment, initialState: LoomAccessibilityDisplay.seeded(initialState, for: document), lazy: false, libraries: libraries, trust: trust,
                              imageSizes: { [weak textSystem = pipeline.textSystem] name in textSystem?.naturalImageSize(name) })
        pipeline.renderer.pagers = runtime.hasPagers
        LoomAccessibilityDisplay.adopt(runtime)
        if let environment = environment as? ContextEnvironment {
            environment.theme = resolvedTheme
            environment.textSystem = pipeline.textSystem
        }
        _ = LoomView.installScrollLibrary
    }
}

extension LoomLayerHost: LoomRuntimeDelegate {
    public var runtime: LoomRuntime { state.runtime }
    public var textSystem: TextSystem { state.pipeline.textSystem }
    public var layoutEngine: LayoutEngine { state.pipeline.layoutEngine }
    public var intrinsicSize: CGSize { state.cycle.intrinsicSize }
    public var renderPasses: Int { state.renderPasses }
    public var hasPendingUpdate: Bool { state.cycle.isScheduled || runtime.hasPendingChanges }

    var pipeline: LoomPipeline { state.pipeline }
    var content: CALayer { state.content }
    var renderer: Renderer { state.pipeline.renderer }
    var needsFittingUpdate: Bool { runtime.hasPendingChanges }
    private var committed: Bool { state.cycle.isCommitted }
    private var hosted: LoomHostedDocument<LoomLayerHost> { LoomHostedDocument(runtime: runtime, host: self) }

    func configureForeground(_ plane: CALayer) {
        renderer.raisedClipsToRoot = false
        renderer.raisedHost = { [weak plane] in plane }
        rebuild()
    }

    public var scale: CGFloat {
        get { pipeline.scale }
        set {
            guard newValue > 0, pipeline.setScale(newValue, root: runtime.root) else { return }
            layer.contentsScale = newValue
            content.contentsScale = newValue
            refreshImageSizes()
            if committed { update(force: true) }
        }
    }

    public var theme: LoomTheme {
        get { state.requestedTheme }
        set { applyTheme(newValue) }
    }

    public var images: LoomImageSource? {
        get { renderer.images }
        set {
            guard newValue !== renderer.images else { return }
            renderer.images = newValue
            textSystem.images = newValue
            refreshImageSizes()
            rebuild()
        }
    }

    public var hostedLayers: LoomHostedLayerFactory? {
        get { renderer.hostedLayers }
        set {
            renderer.hostedLayers = newValue
            rebuild()
        }
    }

    public var mediaVisibilityView: LoomHost? {
        get { state.mediaVisibilityView }
        set {
            guard newValue !== state.mediaVisibilityView else { return }
            state.mediaVisibilityView = newValue
            renderer.mediaVisibilityView = newValue
            renderer.rehostMedia(under: content)
        }
    }

    func attach(document: Document, scale: CGFloat?) {
        layer.contentsScale = pipeline.scale
        Renderer.prepareContentLayer(content)
        content.contentsScale = pipeline.scale
        layer.addSublayer(content)
        renderer.onInlineMedia = { [weak self] in self?.syncPlaysMedia() }
        renderer.onMediaPlaybackEvent = { [weak self] element, event in
            guard let self, let action = element.style.onChange else { return }
            self.runtime.perform(action: action, on: element, arguments: [event])
        }
        runtime.delegate = self
        renderer.loadShaders(of: document) { [weak self] in self?.rebuild() }
    }

    func teardown() {
        let runtime = state.runtime
        let content = state.content
        let stop = {
            runtime.delegate = nil
            runtime.stopSources()
            runtime.cancelScheduledActions()
            content.removeFromSuperlayer()
        }
        if Thread.isMainThread { stop() } else { DispatchQueue.main.async(execute: stop) }
    }

    func applyBackgroundToken() { content.backgroundColor = backgroundToken.flatMap { state.appliedTheme.colorOrNil(.token($0)) } }
    func sizeDidChange() { refresh() }
    func syncStructuralAnimation() {}
    public func updateNow() { update(force: !committed) }
    public func element(id: String) -> Element? { hosted.element(id: id) }
    public func frame(of element: Element) -> CGRect { hosted.frame(of: element) }
    public func element(at point: CGPoint, where match: (Element) -> Bool = { _ in true }) -> Element? { hosted.hit(point, where: match)?.element }
    public func takesClick(at point: CGPoint) -> Bool { hosted.takesClick(at: point) }
    @discardableResult public func click(at point: CGPoint) -> Bool { hosted.click(at: point) }
    public func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { onEmit?(name, args) }
    public func loomRuntimeWillScheduleActions(_ runtime: LoomRuntime) {}
    public func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) { if state.cycle.schedule() { updateLater() } }

    private func updateLater() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.state.cycle.isScheduled else { return }
            self.update(force: false)
        }
    }

    func rootLayerDidLayout() {
        guard state.cycle.needsUpdate(for: layer.bounds.size, sizesToFit: sizesToFit) else { return }
        update(force: false)
    }

    func refresh() { if committed { update(force: false) } }
    private func refreshImageSizes() { if runtime.readsImageSizes { runtime.refreshEnvironment() } }

    func rebuild() {
        guard committed else { return }
        renderer.detach(runtime.root)
        LoomPipeline.touchSubtree(runtime.root)
        runtime.invalidateAllLayout()
        update(force: true)
    }

    private func applyTheme(_ requested: LoomTheme) {
        state.requestedTheme = requested
        state.tokens.read(from: runtime)
        let next = requested.applyingDocumentTokens(runtime.document.meta, state: state.tokens.value)
        let old = state.appliedTheme
        if let environment = runtime.environment as? ContextEnvironment {
            environment.theme = next
            if !next.sameFonts(old) { runtime.refreshEnvironment() }
        }
        state.appliedTheme = next
        defer { refreshImageSizes() }
        content.backgroundColor = backgroundToken.flatMap { next.colorOrNil(.token($0)) }
        guard committed else {
            pipeline.retheme(next, runtime: runtime, keepsLayout: false)
            return
        }
        switch LoomThemeChange(from: old, to: next).step(sameIdentity: next.identity == old.identity) {
        case .recolor, .redraw:
            LoomLayerTransaction.begin(animated: false)
            let result = pipeline.recolor(next, root: runtime.root)
            LoomLayerTransaction.commit()
            if result.reshaped > 0 { update(force: true) }
        case let .rebuild(keepsLayout):
            pipeline.retheme(next, runtime: runtime, keepsLayout: keepsLayout)
            update(force: true)
        }
    }

    func syncPlaysMedia() {
        renderer.layerHostShown = playsMedia
        renderer.updateHostedVisibility()
        guard renderer.hasPlayableMedia else { return }
        renderer.hostedStartDwell = 0
        renderer.updateInlinePlayback(visible: playsMedia ? content.bounds : nil)
    }

    func update(force requestedForce: Bool) {
        guard !state.cycle.isUpdating else { return }
        if state.tokens.isStale(in: runtime) { applyTheme(state.requestedTheme) }
        let force = state.cycle.begin(force: requestedForce)
        defer { state.cycle.end() }
        let result = runtime.flush()
        let measures = state.cycle.measures(width: fittingWidth, changed: force || result.needsLayout)
        let measured = measures ? LoomHostedDocumentCycle.fitted(layoutEngine.size(runtime.root, CGSize(width: fittingWidth ?? .infinity, height: .infinity))) : intrinsicSize
        let size: CGSize
        if sizesToFit {
            size = measured
            if layer.bounds.size != size {
                LoomLayerTransaction.still { layer.bounds = CGRect(origin: .zero, size: size) }
            }
        } else {
            size = layer.bounds.size
        }
        let pass = state.cycle.pass(force: force, needsLayout: result.needsLayout, removes: !result.removed.isEmpty, size: size, contentFrame: content.frame,
                                    animation: result.animation, structuralAnimation: structuralAnimation)
        if pass.laysOut {
            layoutEngine.layout(runtime.root, in: size)
            runtime.endInsertions()
        }
        if pass.renders || !renderer.renderMotion(result.changed, root: runtime.root, moved: nil) {
            renderer.render(runtime.root, removed: result.removed, animation: pass.animation, explicit: pass.isExplicit,
                            flushCurve: force ? nil : result.animationCurve, rootFrame: pass.resized ? CGRect(origin: .zero, size: size) : nil)
            state.renderPasses += 1
        }
        if !renderer.raised.isEmpty { renderer.syncRaised(animation: pass.animation) }
        foregroundSlot?.align()
        if renderer.hasPlayableMedia { syncPlaysMedia() }
        let changedIntrinsic = state.cycle.commit(measured: measured)
        if state.cycle.isScheduled { updateLater() }
        if changedIntrinsic { onIntrinsicSizeChange?(measured) }
        contentSlot?.onScrollPathsChange?()
        onUpdate?()
    }
}
