import Foundation
import LoomCore
import LoomNavigation

final class LoomModalStage {
    let window: LoomPlatformWindow
    let parentView: LoomPlatformView?
    var presents: ((LoomPlatformWindow) -> Bool)?
    private(set) weak var held: LoomPlatformView?
    private let source: (() -> LoomPlatformView?)?
    private let region: (() -> LoomDocumentModal.Region?)?

    init(window: LoomPlatformWindow, parentView: LoomPlatformView?, source: (() -> LoomPlatformView?)?, region: (() -> LoomDocumentModal.Region?)?) {
        self.window = window
        self.parentView = parentView
        self.source = source
        self.region = region
    }

    var hasSource: Bool { source != nil }
    var hasRegion: Bool { region != nil }
    var root: LoomHost? { parentView ?? window.contentView }
    var bounds: CGRect? { root?.bounds }

    func morphCandidate() -> LoomPlatformView? {
        source?().flatMap { offersMorph($0, $0.bounds, isHeld: $0 === held) ? $0 : nil }
    }

    func morphRegionCandidate() -> LoomDocumentModal.Region? {
        region?().flatMap { offersMorph($0.view, $0.rect) ? $0 : nil }
    }

    private func offersMorph(_ view: LoomPlatformView, _ rect: CGRect, isHeld: Bool = false) -> Bool {
        ModalMorphSource.accepts(inWindow: view.window === window, held: isHeld, hidden: view.isHiddenOrHasHiddenAncestor, bounds: rect)
    }

    func hold(_ view: LoomPlatformView) -> () -> Void {
        held = view
        return LoomDocumentModal.host.hold(view)
    }

    func letGo() { held = nil }

    func insertionAnchor(in root: LoomHost, isOverlay: Bool) -> LoomHost? {
        modalInsertionAnchor(
            isOverlay: isOverlay, subviews: { root.appKitView?.subviews ?? [] },
            isOverlayRoot: LoomDocumentModal.isOverlayRoot, isExternalOverlayRoot: { LoomDocumentModal.host.overlayRoot($0) },
            floatsAbove: LoomDocumentModal.host.floatsAbove
        )
    }

    func focus(_ target: LoomFocusTarget?) { window.makeFirstResponder(target as? LoomPlatformResponder) }

    func rect(fromScreen rect: CGRect, in view: LoomPlatformView) -> CGRect {
        view.convert(window.rect(fromScreen: rect), from: nil)
    }
}

extension LoomHost {
    func addHost(_ child: LoomHost, below sibling: LoomHost? = nil) {
        guard let parent = appKitView, let child = child.appKitView else { return }
        if let sibling = sibling?.appKitView {
            parent.addSubview(child, positioned: .below, relativeTo: sibling)
        } else {
            parent.addSubview(child)
        }
    }
}

extension LoomDocumentModal {
    static func hideSource<Source: ModalHeldSource>(_ view: Source) -> () -> Void {
        let hold = ModalSourceHold<Source>()
        hold.hold(view)
        return hold.release
    }
}

final class DocumentModalViewCore {
    let contentControl: LoomViewSlot
    let imageStore = LoomDocumentModalImageStore<LoomPixelImage>()
    var containerBinding = ModalContainerBinding()
    var context: LoomUIContext

    init(contentView: LoomPlatformView, chrome: LoomDocumentModal.Chrome) {
        contentControl = LoomViewSlot(contentView)
        imageStore.images = chrome.images
        context = imageStore.context(chrome.context)
    }

    func makeLoomView(document: Document, state: [String: Value], size: CGSize) -> LoomView {
        LoomView(document: document, context: context, initialState: state, frame: CGRect(origin: .zero, size: size), trust: .app, rendersInitially: false)
    }
}

extension LoomDocumentModalView {
    public final class HostedControl: LoomNativeControl {
        public let view: LoomPlatformView
        public var mountHost: LoomHost { view }

        public init(view: LoomPlatformView) {
            self.view = view
        }

        public func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    typealias Carrier = LoomDocumentModalCarrier

    public var images: [String: LoomPixelImage] {
        get { core.imageStore.images }
        set { core.imageStore.images = newValue }
    }

    public var containerElement: Element? { loomView.element(id: LoomDocumentModalViewPlan.containerElementID) }

    public var containerFrame: CGRect {
        LoomDocumentModalViewPlan.resolvedFrame(elementFrame: containerElement.map { loomView.layoutFrame(of: $0) })
    }

    public var pageFrame: CGRect { frame(of: LoomDocumentModalViewPlan.pageElementID, missing: clipFrame) }
    public var clipFrame: CGRect { frame(of: LoomDocumentModalViewPlan.contentElementID, missing: containerHost.bounds) }

    private func frame(of id: String, missing: CGRect) -> CGRect {
        LoomDocumentModal.relativeFrame(loomView.element(id: id).map { loomView.layoutFrame(of: $0) }, container: containerFrame, missing: missing)
    }

    func configureDocumentModal() {
        view.autoresizingMask = [.width, .height]
        loomView.autoresizingMask = [.width, .height]
        loomView.backgroundToken = "clear"
        loomView.acceptsFocus = false
        containerHost.followsElementFrame = true
        loomView.nativesFollowPaintOrder = true
        loomView.usesWindowPointerForPressTarget = { $0.kind == .button }
        loomView.media = { [weak self] element, _ in self?.makeMedia(element) }
        loomView.onEmit = { [weak self] event, args in self?.onEvent?(event, args) }
        loomView.onUpdate = { [weak self] _ in self?.syncContainer() }
        configurePlatformChrome()
        view.addSubview(loomView)
        Self.joinRunLoopCommit()
        syncContainer()
        if LoomDocumentModalViewPlan.shouldUpdateInitially(isPresented: core.containerBinding.isPresented, hasPendingUpdate: loomView.hasPendingUpdate) { loomView.updateNow() }
        containerHost.frame = containerFrame
    }

    func passesThrough(hit: LoomPlatformView?) -> Bool {
        LoomDocumentModalViewPolicy.passesThrough(redirectsMouse: redirectsMouse, hitsChrome: hit === view || hit === loomView)
    }

    func handleResize() {
        let newSize = bounds.size
        Self.joinRunLoopCommit()
        for (name, value) in LoomDocumentModalViewPolicy.resizeStateValues(size: newSize) {
            loomView.runtime.set(name, value)
        }
        loomView.frame = bounds
        loomView.updateNow()
        onParentResize?(newSize)
    }

    func reattachContainer(_ view: LoomHost) {
        guard view === containerHost else { return }
        loomView.takeSubview(containerHost)
        containerHost.frame = containerFrame
    }

    public func set(_ values: [String: Value], animation: (duration: Double, curve: LoomCurve?)? = nil) {
        guard LoomDocumentModal.apply(values, to: loomView.runtime) else { return }
        Self.joinRunLoopCommit()
        if let animation { loomView.runtime.animateNextFlush(animation.duration, curve: animation.curve) }
        loomView.updateNow()
    }

    public func value(_ key: String) -> Value? {
        loomView.runtime.value(of: key)
    }

    public func refreshContent() {
        loomView.updateIfPending()
        if let element = loomView.element(id: LoomDocumentModalViewPlan.contentElementID) { core.contentControl.applySlot(element) }
    }

    public func update(context: LoomUIContext) {
        Self.joinRunLoopCommit()
        let chromeContext = core.imageStore.context(context)
        core.context = chromeContext
        loomView.update(context: chromeContext)
        refreshContent()
    }

    public func reload(_ document: Document) {
        Self.joinRunLoopCommit()
        loomView.reload(context: core.context, document: document)
        refreshContent()
    }

    func play(_ event: String, _ arguments: [Value], moving carriers: [Carrier] = [], content: LoomPlatformView? = nil, flight: LoomPlatformLayer? = nil, holdsLastFrame: Bool = false, completion: (() -> Void)? = nil) {
        Self.joinRunLoopCommit()
        _ = loomView.handle(event, arguments)
        LoomDocumentModalMotionPlan.run(carriers: carriers, movesValue: value("moves"), completion: completion) { carrier, id, end in
            switch carrier {
            case .chrome:
                return loomView.mirrorKeyframes(of: id, onto: view, holdsLastFrame: holdsLastFrame, completesWhenCut: true, completion: end)
            case .box:
                return loomView.mirrorKeyframes(of: id, onto: containerHost, holdsLastFrame: holdsLastFrame, completesWhenCut: true, completion: end)
            case .content:
                return content.map { loomView.mirrorKeyframes(of: id, onto: $0, holdsLastFrame: holdsLastFrame, completesWhenCut: true, completion: end) } ?? false
            case .flight:
                return flight.map { loomView.mirrorKeyframes(of: id, onto: $0, holdsLastFrame: holdsLastFrame, completesWhenCut: true, completion: end) } ?? false
            }
        }
        loomView.forgetKeyframeMirrors()
    }

    public func play(_ event: String, _ arguments: [Value], onto elements: [String: [String]]) {
        Self.joinRunLoopCommit()
        _ = loomView.handle(event, arguments)
        for (carrier, ids) in elements {
            for id in ids {
                guard let layer = loomView.element(id: id)?.appKitLayer else { continue }
                _ = loomView.mirrorKeyframes(of: LoomDocumentModalViewPlan.motionKey(for: carrier), onto: layer)
            }
        }
        loomView.forgetKeyframeMirrors()
    }

    private func makeMedia(_ element: Element) -> LoomNativeControl? {
        switch LoomDocumentModal.MediaSlot(element.style.image) {
        case .content: return core.contentControl
        case .footer: return footerView.map { HostedControl(view: $0) }
        case nil: return nil
        }
    }

    func syncContainer() {
        switch core.containerBinding.update(containerElement, isMorphing: isMorphing) {
        case .unchanged:
            break
        case let .attach(element):
            if LoomDocumentModalViewPlan.shouldAttachContainer(isAttached: containerHost.superview != nil) { loomView.addSubview(containerHost) }
            loomView.setPresentationHosts([(element, containerHost)])
        case .detach:
            loomView.setPresentationHosts([])
            containerHost.removeFromSuperview()
        }
    }
}

struct ModalLiveControl {
    let layer: LoomPlatformLayer
    let host: LoomPlatformView
}

extension ModalMorphOrigin.Control where Image == LoomPixelImage, Corners == LoomPlatformCorners, Live == ModalLiveControl {
    init(view: LoomPlatformView, isHeld: Bool, in target: LoomPlatformView, shape: @escaping (LoomPlatformView) -> (radius: CGFloat, corners: LoomPlatformCorners)) {
        let source = view as? LoomMorphLiveLandingSource
        self.init(isHeld: isHeld, landsLive: source != nil, live: {
            guard let layer = source?.morphLandingLayer, let host = view.superview else { return nil }
            return ModalLiveControl(layer: layer, host: host)
        }, shape: {
            let rect = target.convert(view.bounds, from: view)
            let outline = shape(view)
            return .init(rect: rect, radius: outline.radius, corners: outline.corners)
        })
    }

    init(region: LoomDocumentModal.Region, isHeld: Bool, in target: LoomPlatformView) {
        self.init(isHeld: isHeld, landsLive: region.landingLayer != nil, live: {
            region.landingLayer?().map { ModalLiveControl(layer: $0, host: region.view) }
        }, shape: {
            .init(rect: target.convert(region.rect, from: region.view), radius: region.cornerRadius, corners: LoomModalMorph.allCorners)
        })
    }
}
