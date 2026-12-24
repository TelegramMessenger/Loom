#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

public protocol LoomViewSurface: AnyObject {
    var session: LoomLayoutSession { get }
    var measuresText: Bool { get }
    func wear(_ theme: LoomTheme)
    func report(to view: LoomRuntimeDelegate)
}

public extension LoomViewSurface {
    var measuresText: Bool { true }
    func report(to view: LoomRuntimeDelegate) { session.runtime.delegate = view }
}

public struct LoomViewSurfaceRequest {
    public let document: Document
    public let context: LoomUIContext
    public let state: [String: Value]
    public let trust: LoomTrust
    public let environment: LoomEnvironment
}

public enum LoomWindowChange {
    case attachment(LoomPlatformWindow?)
    case backingProperties(LoomPlatformWindow)
}

final class LoomPlainSurface: LoomViewSurface {
    let session: LoomLayoutSession
    #if !canImport(CoreText)
    private let measurer = LoomLabelMeasurer()
    #else
    private let measurer = LoomEmptyMeasurer()
    #endif

    init(_ request: LoomViewSurfaceRequest) {
        session = LoomLayoutSession(document: request.document, state: request.state, measurer: measurer, environment: request.environment,
                                    libraries: request.context.libraries, trust: request.trust, visibleRowsOnly: request.context.virtualizesLists)
        wear(request.context.theme)
    }

    func wear(_ theme: LoomTheme) {
        #if !canImport(CoreText)
        measurer.theme = theme
        #endif
        session.runtime.root.invalidateSubtreeLayout()
    }
}

#if canImport(CoreText)
private final class LoomEmptyMeasurer: TextMeasurer {
    func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
    func imageSize(_ element: Element) -> CGSize { .zero }
}
#endif

public final class LoomView: LoomHostView, LoomRuntimeDelegate, LoomDocumentHost, LoomHorizontalScrollConsumer {
    private struct Waiting { weak var view: LoomView? }

    public static var makeSurface: ((LoomViewSurfaceRequest) -> LoomViewSurface?)?
    private static var waiting: [Waiting] = []

    public private(set) var surface: LoomViewSurface
    public private(set) var trust: LoomTrust
    public private(set) var context: LoomUIContext
    public var runtime: LoomRuntime { surface.session.runtime }
    public var layoutEngine: LayoutEngine { surface.session.engine }
    public var images: LoomImageSource?
    public var media: LoomNativeControlFactory? { didSet { rebuildSlots() } }
    public var backgroundToken = "background" { didSet { if backgroundToken != oldValue { LoomHostMotion.requestFrame() } } }
    public var acceptsFocus = true
    public var passesThroughUnpainted = false
    public var onEmit: ((String, [Value]) -> Void)?
    public var onFrameSizeChange: ((_ previous: CGSize, _ current: CGSize) -> Void)?
    public var onHostLayout: (() -> Void)?
    public var onWindowChange: ((LoomWindowChange) -> Void)?
    public var hostHitTest: ((CGPoint, () -> LoomHostView?) -> LoomHostView?)?
    private var slots: LoomNativeSlotRegistry?
    private var mounted: [Element] = []
    private(set) var committed = false
    private var updating = false
    private var queued = false

    public init(document: Document, context: LoomUIContext, initialState: [String: Value] = [:], frame: CGRect = .zero, images: LoomImageSource? = nil,
                media: LoomNativeControlFactory? = nil, trust: LoomTrust = .untrusted, startsSources: Bool = true, rendersInitially: Bool = true) {
        self.context = context
        self.trust = trust
        self.images = images
        self.media = media
        surface = Self.surface(for: document, context: context, state: initialState, trust: trust)
        super.init(frame: frame)
        autoresizesSubviews = true
        rebuildSlots()
        surface.report(to: self)
        if startsSources { runtime.activateSources() }
        if rendersInitially { updateNow() }
    }

    required public convenience init(frame: CGRect) {
        self.init(document: ContainerLayout.document, context: LoomUIContext(theme: .light, localize: { $0 }), frame: frame)
    }

    deinit { runtime.stopSources() }

    private static func surface(for document: Document, context: LoomUIContext, state: [String: Value], trust: LoomTrust) -> LoomViewSurface {
        let request = LoomViewSurfaceRequest(document: document, context: context, state: state, trust: trust, environment: context.makeEnvironment())
        return makeSurface.flatMap { $0(request) } ?? LoomPlainSurface(request)
    }

    public var theme: LoomTheme {
        get { context.theme }
        set {
            context.theme = newValue
            surface.wear(newValue)
            LoomHostMotion.requestFrame()
            if committed { updateNow() }
        }
    }

    public override var shownColor: LoomColor { backgroundColor.alpha > 0 ? backgroundColor : theme.color(ColorRef(string: backgroundToken), default: "clear") }
    public var paintsDocument: Bool { runtime.root.hasChildren || !runtime.root.kind.isTransparent }
    public var hasPendingUpdate: Bool { runtime.hasPendingChanges || !committed }

    public func updateNow() {
        guard !updating, surface.measuresText else { return }
        updating = true
        _ = surface.session.layout(in: frame.size)
        committed = true
        mountSlots()
        updating = false
        LoomHostMotion.requestFrame()
        onHostLayout?()
        if runtime.hasPendingChanges { enqueue() }
    }

    public func updateIfPending() {
        if hasPendingUpdate { updateNow() }
    }

    public static func updateWaiting() {
        let views = waiting
        waiting.removeAll()
        for entry in views {
            guard let view = entry.view else { continue }
            view.queued = false
            view.updateIfPending()
        }
    }

    private func enqueue() {
        guard committed, !queued else { return }
        queued = true
        Self.waiting.append(Waiting(view: self))
        LoomHostMotion.requestFrame()
        if Self.waiting.count == 1 { DispatchQueue.main.async { Self.updateWaiting() } }
    }

    public func handle(_ name: String, _ arguments: [Value] = [], directInput: Bool = false) -> Bool {
        let handled = runtime.handle(name, arguments, directInput: directInput)
        if handled { updateNow() }
        return handled
    }

    public func publish(_ name: String, _ value: Value) {
        if Thread.isMainThread { runtime.set(name, value) } else { runtime.publish(name, value) }
    }

    public func install(libraries: LoomLibraries) {
        runtime.libraries = libraries
        updateNow()
    }

    public func update(context: LoomUIContext, document: Document? = nil) {
        let next = document ?? runtime.document
        self.context = context
        guard next != runtime.document else {
            (runtime.environment as? ContextEnvironment)?.theme = context.theme
            theme = context.theme
            return
        }
        let retired = runtime, secrets = retired.secretSlotNames
        var state: [String: Value] = [:]
        for slot in retired.document.state where !secrets.contains(slot.name) { state[slot.name] = retired.value(of: slot.name) }
        retired.stopSources()
        retired.cancelPendingAwaits()
        retired.delegate = nil
        surface = Self.surface(for: next, context: context, state: state, trust: trust)
        retired.replacement = runtime
        surface.report(to: self)
        rebuildSlots()
        runtime.activateSources()
        if committed { updateNow() }
    }

    public func element(id: String) -> Element? {
        func visit(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            for child in element.children where element.hostsChosenAlternative(child) {
                if let found = visit(child) { return found }
            }
            return nil
        }
        return visit(runtime.root)
    }

    public func element(withId id: String) -> Element? { element(id: id) }

    public func rect(of element: Element) -> CGRect { hosted.frame(of: element) }

    public func takesClick(at point: CGPoint) -> Bool { hosted.takesClick(at: point) }

    @discardableResult public func click(at point: CGPoint) -> Bool {
        guard hosted.click(at: point) else { return false }
        updateIfPending()
        return true
    }

    public func consumesHorizontalScroll(atWindowPoint point: CGPoint) -> Bool {
        let local = convert(point, from: nil)
        return hosted.hit(local) { $0.kind == .hscroll && $0.contentSize.width > $0.frame.width } != nil
    }

    private var hosted: LoomHostedDocument<LoomStillPoses> {
        LoomHostedDocument(runtime: runtime) { element, _ in !element.style.hidden }
    }

    private func rebuildSlots() {
        slots = nil
        mounted = []
        guard let media else { return }
        slots = LoomNativeSlotRegistry(host: self, factory: media, attach: { parent, child in
            guard let parent = parent.hostView, let child = child.hostView else { return }
            parent.addSubview(child)
        }, onChange: { [weak self] element, value in
            guard let self else { return }
            if let change = element.style.onChange { self.runtime.perform(action: change, on: element, arguments: [value], directInput: true) }
        })
        if committed { mountSlots() }
    }

    private func mountSlots() {
        guard let slots else { return }
        var live: [Element] = []
        func visit(_ element: Element) {
            guard !element.style.hidden else { return }
            if element.kind == .media { live.append(element) }
            for child in element.children where element.hostsChosenAlternative(child) { visit(child) }
        }
        visit(runtime.root)
        for element in mounted where !live.contains(where: { $0 === element }) { slots.unmount(element) }
        mounted = live
        for element in live { slots.mount(element, frame: rect(of: element), theme: theme) }
    }

    public override func frameSizeDidChange(from previous: CGSize) {
        super.frameSizeDidChange(from: previous)
        if committed { updateNow() }
        onFrameSizeChange?(previous, frame.size)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { updateIfPending() }
        onWindowChange?(.attachment(window))
    }

    public override func hitTest(_ point: CGPoint) -> LoomHostView? {
        guard let hostHitTest else { return paintedHit(point) }
        return hostHitTest(point) { paintedHit(point) }
    }

    private func paintedHit(_ point: CGPoint) -> LoomHostView? {
        let hit = super.hitTest(point)
        guard hit === self, passesThroughUnpainted else { return hit }
        return takesClick(at: CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)) ? self : nil
    }

    public func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { onEmit?(name, args) }
    public func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) { enqueue() }
}

private final class LoomStillPoses: LoomHitPoseHost {
    static func localPose(_ e: Element) -> LoomTransform3D? { nil }
}
#endif
