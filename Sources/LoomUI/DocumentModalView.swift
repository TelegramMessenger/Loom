import AppKit
import LoomCore

public final class LoomDocumentModalView: LoomPresentationSlot {
    final class ContentSlot: LoomNativeSlot {
        let view: NSView

        init(wrapper: NSView) {
            view = wrapper
        }
    }

    public final class HostedControl: LoomNativeControl {
        public let view: NSView

        public init(view: NSView) {
            self.view = view
        }

        public func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    private final class ImageStore {
        var images: [String: CGImage] = [:]
        var base: ((String) -> CGImage?)?

        func context(_ context: LoomUIContext) -> LoomUIContext {
            base = context.theme.images
            var context = context
            context.theme.images = { [weak self] name in
                guard let self else { return nil }
                return images[name] ?? base?(name)
            }
            return context
        }
    }

    enum Carrier: String {
        case chrome
        case box
        case content
        case flight
    }

    public let loomView: LoomView
    public let containerHost = LoomPresentationHost(frame: .zero)
    public let contentView = LoomLayerSlot(interactive: true).view
    let contentControl: ContentSlot
    public var isOverlay = false
    public var redirectsMouse = false
    var isPassivePreview = false
    public var isMorphing = false
    public var onEvent: ((String, [Value]) -> Void)?
    public var onParentResize: ((NSSize) -> Void)?
    public var footerView: NSView?
    private let imageStore = ImageStore()
    private var presented = false
    private weak var presentedElement: Element?
    private var context: LoomUIContext

    public var images: [String: CGImage] {
        get { imageStore.images }
        set { imageStore.images = newValue }
    }

    public init(frame: NSRect, chrome: LoomDocumentModal.Chrome) {
        contentView.autoresizesSubviews = false
        contentView.setAccessibilityElement(false)
        contentView.layerContentsRedrawPolicy = .never
        contentControl = ContentSlot(wrapper: contentView)
        imageStore.images = chrome.images
        footerView = chrome.footerView
        let chromeContext = imageStore.context(chrome.context)
        context = chromeContext
        loomView = LoomView(document: chrome.document, context: chromeContext, initialState: chrome.state, frame: NSRect(origin: .zero, size: frame.size), trust: .app, rendersInitially: false)
        super.init(frame: frame)
        route = { [weak self] hit, _ in
            guard let self else { return hit }
            return self.redirectsMouse && (hit === self.view || hit === self.loomView) ? nil : hit
        }
        view.layerContentsRedrawPolicy = .never
        view.autoresizingMask = [.width, .height]
        cursor = { LoomDocumentModal.host.arrowCursor() }
        loomView.autoresizingMask = [.width, .height]
        loomView.backgroundToken = "clear"
        loomView.acceptsFocus = false
        containerHost.followsElementFrame = true
        loomView.nativesFollowPaintOrder = true
        loomView.usesWindowPointerForPressTarget = { $0.kind == .button }
        loomView.media = { [weak self] element, _ in
            self?.makeMedia(element)
        }
        loomView.onEmit = { [weak self] event, args in
            self?.onEvent?(event, args)
        }
        loomView.onUpdate = { [weak self] _ in
            self?.syncContainer()
        }
        view.addSubview(loomView)
        LoomDocumentModalView.joinRunLoopCommit()
        presentContainer()
        if !presented || loomView.hasPendingUpdate { loomView.updateNow() }
        containerHost.frame = containerFrame
    }

    override var retainWhilePresented: Bool { true }
    override var passive: Bool { isPassivePreview }
    override var blocksScroll: Bool { !redirectsMouse }

    override func resize(from previous: CGSize) {
        let newSize = bounds.size
        LoomDocumentModalView.joinRunLoopCommit()
        loomView.runtime.set("bw", .double(Double(newSize.width)))
        loomView.runtime.set("bh", .double(Double(newSize.height)))
        loomView.frame = bounds
        loomView.updateNow()
        onParentResize?(newSize)
    }

    public var containerElement: Element? { loomView.element(id: "modal.container") }

    public var containerFrame: NSRect {
        guard let element = containerElement else { return .zero }
        return loomView.layoutFrame(of: element)
    }

    public var pageFrame: NSRect {
        LoomDocumentModal.relativeFrame(loomView.element(id: "modal.page").map { loomView.layoutFrame(of: $0) },
                                        container: containerFrame, missing: clipFrame)
    }

    public var clipFrame: NSRect {
        LoomDocumentModal.relativeFrame(loomView.element(id: "modal.content").map { loomView.layoutFrame(of: $0) },
                                        container: containerFrame, missing: containerHost.bounds)
    }

    @discardableResult
    private func presentContainer() -> Element? {
        guard let element = containerElement else {
            if presented {
                presented = false
                presentedElement = nil
                loomView.setPresentationHosts([])
                containerHost.removeFromSuperview()
            }
            return nil
        }
        if presentedElement === element { return element }
        if containerHost.superview == nil {
            loomView.addSubview(containerHost)
        }
        presented = true
        presentedElement = element
        loomView.setPresentationHosts([(element, containerHost)])
        return element
    }

    func reattachContainer(_ view: NSView) {
        guard view === containerHost else { return }
        loomView.addSubview(containerHost)
        containerHost.frame = containerFrame
    }

    private func syncContainer() {
        guard !isMorphing else { return }
        presentContainer()
    }

    public func set(_ values: [String: Value], animation: (duration: Double, curve: LoomCurve?)? = nil) {
        guard LoomDocumentModal.apply(values, to: loomView.runtime) else { return }
        LoomDocumentModalView.joinRunLoopCommit()
        if let animation { loomView.runtime.animateNextFlush(animation.duration, curve: animation.curve) }
        loomView.updateNow()
    }

    public func value(_ key: String) -> Value? {
        loomView.runtime.value(of: key)
    }

    public func refreshContent() {
        if let element = loomView.element(id: "modal.content") { contentControl.applySlot(element) }
    }

    public func update(context: LoomUIContext) {
        LoomDocumentModalView.joinRunLoopCommit()
        let chromeContext = imageStore.context(context)
        self.context = chromeContext
        loomView.update(context: chromeContext)
        refreshContent()
    }

    #if DEBUG
    public func reload(_ document: Document) {
        LoomDocumentModalView.joinRunLoopCommit()
        loomView.reload(context: context, document: document)
        refreshContent()
    }
    #endif

    public static func joinRunLoopCommit() {
        CATransaction.setValue(true, forKey: "modal.chrome")
    }

    func play(_ event: String, _ arguments: [Value], moving carriers: [Carrier] = [], content: NSView? = nil, flight: CALayer? = nil, holdsLastFrame: Bool = false, completion: (() -> Void)? = nil) {
        LoomDocumentModalView.joinRunLoopCommit()
        loomView.handle(event, arguments)
        var done: String?
        if case let .record(moves)? = value("moves") { done = moves["done"]?.asString }
        var pending = completion
        for carrier in carriers {
            let ends = carrier.rawValue == done
            let id = "modal.motion." + carrier.rawValue
            let end = ends ? pending : nil
            let applied: Bool
            switch carrier {
            case .chrome:
                applied = loomView.mirrorKeyframes(of: id, onto: view, holdsLastFrame: holdsLastFrame, completesWhenCut: true, completion: end)
            case .box:
                applied = loomView.mirrorKeyframes(of: id, onto: containerHost, holdsLastFrame: holdsLastFrame, completesWhenCut: true, completion: end)
            case .content:
                applied = content.map { loomView.mirrorKeyframes(of: id, onto: $0, holdsLastFrame: holdsLastFrame, completesWhenCut: true, completion: end) } ?? false
            case .flight:
                applied = flight.map { loomView.mirrorKeyframes(of: id, onto: $0, holdsLastFrame: holdsLastFrame, completesWhenCut: true, completion: end) } ?? false
            }
            if applied, ends {
                pending = nil
            }
        }
        loomView.forgetKeyframeMirrors()
        pending?()
    }

    public func play(_ event: String, _ arguments: [Value], onto elements: [String: [String]]) {
        LoomDocumentModalView.joinRunLoopCommit()
        loomView.handle(event, arguments)
        for (carrier, ids) in elements {
            for id in ids {
                guard let layer = loomView.element(id: id)?.renderObject as? CALayer else { continue }
                loomView.mirrorKeyframes(of: "modal.motion." + carrier, onto: layer)
            }
        }
        loomView.forgetKeyframeMirrors()
    }

    private func makeMedia(_ element: Element) -> LoomNativeControl? {
        switch LoomDocumentModal.MediaSlot(element.style.image) {
        case .content: return contentControl
        case .footer: return footerView.map(HostedControl.init(view:))
        case nil: return nil
        }
    }
}
