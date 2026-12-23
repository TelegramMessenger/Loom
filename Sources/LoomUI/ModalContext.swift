import AppKit
import LoomCore
import LoomNavigation

public enum LoomModalMorphContext {
    public struct Snapshot {
        public let image: CGImage
        public let screenRect: CGRect

        public init(image: CGImage, screenRect: CGRect) {
            self.image = image
            self.screenRect = screenRect
        }
    }

    public static let snapshotMaxAge: CFAbsoluteTime = ModalMorphSource.snapshotMaxAge
    public static let ownerMaxAge: CFAbsoluteTime = ModalMorphSource.ownerMaxAge

    public static var acceptsOwner: (NSView) -> Bool = { view in
        view is LoomAttributedText || view is LoomPresentationHost
    }

    private static let sources = ModalContextPolicy<NSView>()
    private static let regions = ModalContextPolicy<InteractionContentAnchor.Region>()

    public static var current: (() -> NSView?)? { sources.current }
    public static var currentRegion: (() -> InteractionContentAnchor.Region?)? { regions.current }

    public static func withRegion<Result>(_ region: (() -> InteractionContentAnchor.Region?)?, perform action: () throws -> Result) rethrows -> Result {
        try regions.withSource(region, perform: action)
    }

    private static let handoff = ModalMorphHandoff<CGImage, NSView>()

    public static func withSource<Result>(_ source: (() -> AnyObject?)?, perform action: () throws -> Result) rethrows -> Result {
        try sources.withSource(source.map { source in { source() as? NSView } }, perform: action)
    }

    public static func withSource<Result>(host: AnyObject?, perform action: () throws -> Result) rethrows -> Result {
        try sources.withSource(host: host, perform: action)
    }

    public static func register(image: CGImage, screenRect: CGRect) {
        let registration = handoff.register(image: image, screenRect: screenRect, at: CFAbsoluteTimeGetCurrent())
        DispatchQueue.main.asyncAfter(deadline: .now() + snapshotMaxAge + 0.05) {
            handoff.expire(registration)
        }
    }

    public static func clear() {
        handoff.clear()
    }

    public static var hasSnapshot: Bool { handoff.hasSnapshot }

    public static func consumeSnapshot() -> Snapshot? {
        handoff.consumeSnapshot(at: CFAbsoluteTimeGetCurrent()).map { Snapshot(image: $0.image, screenRect: $0.screenRect) }
    }

    public static func registerOwner(_ host: LoomHost) {
        let view = (host as? NSView).flatMap { acceptsOwner($0) ? $0 : nil }
        handoff.registerOwner(view, at: CFAbsoluteTimeGetCurrent())
    }

    public static func clearOwner(_ host: LoomHost) {
        if let view = host as? NSView { handoff.clearOwner(view) }
    }

    public static func consumeOwner() -> NSView? {
        handoff.consumeOwner(at: CFAbsoluteTimeGetCurrent()) { $0.window == nil ? nil : $0.bounds }
    }
}

public final class LoomModalOverlayPresentation: ModalOverlayHost {
    final class OverlayWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    private static let overlays = ModalOverlayRegistry<LoomModalOverlayPresentation>()

    public static var presentationParent: (NSWindow) -> NSWindow? = { _ in nil }

    public let window: NSWindow
    public private(set) weak var sourceWindow: NSWindow?
    public private(set) weak var mainWindow: NSWindow?
    private var observers: [NSObjectProtocol] = []
    let hostedPresentation: AnyObject?
    private var removeHostedCloseObserver: (() -> Void)?

    public static func resolve(for requested: NSWindow) -> LoomModalOverlayPresentation? {
        overlays.resolve(
            for: requested,
            keyWindow: { NSApp.keyWindow },
            parent: { presentationParent($0) },
            isVisible: { $0.isVisible },
            create: LoomModalOverlayPresentation.init(main:source:)
        )
    }

    public static func adopt(
        window: NSWindow,
        main: NSWindow?,
        source: NSWindow?,
        retaining host: AnyObject,
        observeClosing: (@escaping () -> Void) -> (() -> Void)
    ) -> LoomModalOverlayPresentation {
        overlays.adopt(window: window, host: host) {
            let presentation = LoomModalOverlayPresentation(window: window, main: main, source: source, host: host)
            presentation.removeHostedCloseObserver = observeClosing { [weak presentation] in
                guard let presentation else { return }
                LoomModalView.dismissAll(in: presentation)
            }
            return presentation
        }
    }

    private init(window: NSWindow, main: NSWindow?, source: NSWindow?, host: AnyObject) {
        self.window = window
        mainWindow = main
        sourceWindow = source
        hostedPresentation = host
    }

    private init(main: NSWindow, source: NSWindow) {
        mainWindow = main
        sourceWindow = source
        hostedPresentation = nil
        let window = OverlayWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = false
        window.level = source.level
        window.collectionBehavior = [.fullScreenAuxiliary]
        window.appearance = main.appearance
        window.colorSpace = main.colorSpace
        window.contentView?.wantsLayer = true
        self.window = window
        updateFrame()
        source.addChildWindow(window, ordered: .above)
        for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: main, queue: .main) { [weak self] _ in
                self?.updateFrame()
            })
        }
        for closing in [main, source] {
            observers.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: closing, queue: .main) { [weak self] _ in
                guard let self else { return }
                LoomModalView.dismissAll(in: self)
            })
        }
    }

    deinit {
        removeHostedCloseObserver?()
        guard hostedPresentation == nil else { return }
        let wasKey = window.isKeyWindow
        window.parent?.removeChildWindow(window)
        window.orderOut(nil)
        observers.forEach(NotificationCenter.default.removeObserver)
        if wasKey, let sourceWindow, sourceWindow.isVisible {
            sourceWindow.makeKey()
        }
    }

    public func contains(_ window: NSWindow) -> Bool {
        self.window === window || mainWindow === window || sourceWindow === window
    }

    private func updateFrame() {
        guard let mainWindow, let view = mainWindow.contentView else { return }
        window.setFrame(mainWindow.convertToScreen(view.convert(view.bounds, to: nil)), display: true)
    }
}

public protocol InteractionContentViewProtocol: AnyObject {
    func contentInteractionView(for stableId: AnyHashable, animateIn: Bool) -> NSView?
    func contentInteractionAnchor(for stableId: AnyHashable, animateIn: Bool) -> InteractionContentAnchor?
    func interactionControllerDidFinishAnimation(interactive: Bool, for stableId: AnyHashable)
    func addAccesoryOnCopiedView(for stableId: AnyHashable, view: NSView)
}

public extension InteractionContentViewProtocol {
    func contentInteractionView(for stableId: AnyHashable, animateIn: Bool) -> NSView? { nil }
    func addAccesoryOnCopiedView(for stableId: AnyHashable, view: NSView) {}

    func contentInteractionAnchor(for stableId: AnyHashable, animateIn: Bool) -> InteractionContentAnchor? {
        contentInteractionView(for: stableId, animateIn: animateIn).map(InteractionContentAnchor.init(view:))
    }
}

public struct InteractionContentAnchor {
    public struct Region {
        public let view: NSView
        public let rect: NSRect

        public init(view: NSView, rect: NSRect) {
            self.view = view
            self.rect = rect
        }

        public init(host: LoomHost, rect: CGRect) { self.init(view: host as! NSView, rect: rect) }
    }

    public struct Resolved {
        public let screenFrame: NSRect
        fileprivate let view: NSView
        fileprivate let region: NSRect?

        public func frame(in target: NSView) -> NSRect? {
            InteractionContentAnchor.frame(in: target.window) { window in
                target.convert(window.convertFromScreen(screenFrame), from: nil)
            }
        }

        public func snapshotView() -> NSView? {
            guard let region else { return view.copy() as? NSView }
            let snapshot = NSView(frame: NSRect(origin: .zero, size: region.size))
            snapshot.wantsLayer = true
            snapshot.layer?.contents = LoomModalMorph.controlImage(view, rect: region)
            return snapshot
        }

        public func transitionImage() -> LoomImage? {
            if let region {
                return LoomModalMorph.controlImage(view, rect: region).map { LoomImage($0, size: region.size) }
            }
            guard let snapshot = snapshotView(), let contents = snapshot.layer?.contents,
                  CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return nil }
            return LoomImage(contents as! CGImage, size: snapshot.frame.size)
        }
    }

    private let source: () -> (view: NSView, region: NSRect?)?

    public init(view: NSView) {
        source = { [weak view] in view.map { ($0, nil) } }
    }

    public init(host: LoomHost) { self.init(view: host as! NSView) }

    public func child(_ index: Int) -> InteractionContentAnchor? {
        source().flatMap { Self.child(index, in: $0.view.subviews) }.map(Self.init(view:))
    }

    public init(region: @escaping () -> Region?) {
        source = { region().map { ($0.view, $0.rect) } }
    }

    public var isAttached: Bool { source()?.view.window != nil }

    public func resolve() -> Resolved? {
        guard let source = source(),
              let screenFrame = Self.resolve(in: source.view.window, rect: source.region ?? source.view.bounds, convert: { window, rect in
                  window.convertToScreen(source.view.convert(rect, to: nil))
              }) else { return nil }
        return Resolved(screenFrame: screenFrame, view: source.view, region: source.region)
    }
}

extension LoomModalMorph {
    public static var roundedCornerRadius: ((NSView) -> CGFloat?)?

    static func systemReducesMotion() -> Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static func systemScreenHeight() -> CGFloat? { NSScreen.screens.first?.frame.height }
    static func systemBeep() { NSSound.beep() }

    private static let settings = LoomModalTransition.Settings(
        reduceMotion: { LoomModalMorph.reduceMotion() },
        durationScale: { LoomModalMorph.durationScale() },
        snapshot: snapshotImage,
        configureMask: { $0.actions = ["position": NSNull(), "bounds": NSNull(), "path": NSNull()] },
        prepareViews: LoomModalView.prepare,
        makeDelegate: LoomAnimationCompletion.init
    )

    @discardableResult
    public static func open(host: NSView, realView: NSView?, liveContent: NSView?, restoreLiveContent: ((NSView) -> Void)? = nil, controlImage: CGImage?, modalImage: CGImage?, backgroundColor: CGColor?, borderWidth: CGFloat = 0, borderColor: CGColor? = nil, cornerRadius: CGFloat, controlCornerRadius: CGFloat, controlCorners: CACornerMask = LoomModalMorph.allCorners, from controlRect: NSRect, to modalRect: NSRect, completion: @escaping () -> Void) -> LoomModalMorph? {
        LoomModalTransition.open(host: host, realView: realView, liveContent: liveContent, restoreLiveContent: restoreLiveContent,
                                 controlImage: controlImage, modalImage: modalImage, backgroundColor: backgroundColor,
                                 borderWidth: borderWidth, borderColor: borderColor, cornerRadius: cornerRadius,
                                 controlCornerRadius: controlCornerRadius, controlCorners: controlCorners,
                                 from: controlRect, to: modalRect, settings: settings, completion: completion).map(LoomModalMorph.init)
    }

    @discardableResult
    public static func close(host: NSView, realView: NSView?, liveContent: NSView?, restoreLiveContent: ((NSView) -> Void)? = nil, controlImage: CGImage?, modalImage: CGImage?, backgroundColor: CGColor?, borderWidth: CGFloat = 0, borderColor: CGColor? = nil, cornerRadius: CGFloat, controlCornerRadius: CGFloat, controlCorners: CACornerMask = LoomModalMorph.allCorners, to controlRect: NSRect, from modalRect: NSRect, liveControl: (layer: CALayer, host: NSView)? = nil, startingFrame: NSRect? = nil, completion: @escaping () -> Void) -> LoomModalMorph? {
        LoomModalTransition.close(host: host, realView: realView, liveContent: liveContent, restoreLiveContent: restoreLiveContent,
                                 controlImage: controlImage, modalImage: modalImage, backgroundColor: backgroundColor,
                                 borderWidth: borderWidth, borderColor: borderColor, cornerRadius: cornerRadius,
                                 controlCornerRadius: controlCornerRadius, controlCorners: controlCorners,
                                 to: controlRect, from: modalRect, liveControl: liveControl, startingFrame: startingFrame, settings: settings, completion: completion).map(LoomModalMorph.init)
    }

    static func displayedBounds(_ view: NSView) -> NSRect {
        LoomModalTransition.displayedBounds(view)
    }

    public static func controlImage(_ view: NSView) -> CGImage? {
        ModalMorphCapture.controlImage(isAttached: view.window != nil, size: view.bounds.size, hasChildren: !view.subviews.isEmpty, contents: {
            guard let contents = view.layer?.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return nil }
            return (contents as! CGImage)
        }, capture: { controlImage(view, rect: displayedBounds(view)) })
    }

    public static func controlImage(_ view: NSView, rect: NSRect) -> CGImage? {
        ModalMorphCapture.request(rect: rect, windowNumber: view.window?.windowNumber) { rect in
            view.window?.convertToScreen(view.convert(rect, to: nil)) ?? rect
        }.flatMap(image)
    }

    public static func snapshotImage(_ view: NSView) -> CGImage? {
        ModalMorphCapture.snapshot(size: view.bounds.size, cached: {
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
            view.cacheDisplay(in: view.bounds, to: rep)
            return rep.cgImage
        }, isBlank: isMostlyBlank, rendered: { renderToImage(view) })
    }

    private static func renderToImage(_ view: NSView) -> CGImage? {
        guard let layer = view.layer else {
            return nil
        }
        let scale = view.window?.loomRasterScale ?? 2
        guard let (width, height) = LoomModalMorphGeometry.snapshotPixelSize(boundsSize: view.bounds.size, scale: scale),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        forceLayerDisplay(view)
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: scale, y: -scale)
        layer.render(in: ctx)
        return ctx.makeImage()
    }

    private static func forceLayerDisplay(_ view: NSView) {
        view.layer?.setNeedsDisplay()
        view.layer?.displayIfNeeded()
        for subview in view.subviews {
            forceLayerDisplay(subview)
        }
    }

    public static func controlShape(_ view: NSView, coverageRatio: CGFloat = 0.7) -> (radius: CGFloat, corners: CACornerMask) {
        LoomModalMorphGeometry.controlShape(
            root: view,
            allCorners: allCorners,
            coverageRatio: coverageRatio,
            boundsSize: { $0.bounds.size },
            overrideRadius: { roundedCornerRadius?($0) },
            providedShape: { ($0 as? LoomMorphCornerProviding).map { ($0.morphCornerRadius, $0.morphCorners) } },
            layerCornerRadius: { $0.layer?.cornerRadius ?? 0 },
            children: { $0.subviews }
        )
    }
}

struct ModalLiveControl {
    let layer: CALayer
    let host: NSView
}

extension ModalMorphOrigin.Control where Image == CGImage, Corners == CACornerMask {
    init(view: NSView, isHeld: Bool, in target: NSView, shape: @escaping (NSView) -> (radius: CGFloat, corners: CACornerMask), live: @escaping (CALayer, NSView) -> Live) {
        let source = view as? LoomMorphLiveLandingSource
        self.init(isHeld: isHeld, landsLive: source != nil, live: {
            guard let layer = source?.morphLandingLayer, let host = view.superview else { return nil }
            return live(layer, host)
        }, shape: {
            let rect = target.convert(view.bounds, from: view)
            let outline = shape(view)
            return .init(rect: rect, radius: outline.radius, corners: outline.corners)
        })
    }
}

extension ModalMorphOrigin.Control where Image == CGImage, Corners == CACornerMask, Live == ModalLiveControl {
    init(view: NSView, isHeld: Bool, in target: NSView, shape: @escaping (NSView) -> (radius: CGFloat, corners: CACornerMask)) {
        self.init(view: view, isHeld: isHeld, in: target, shape: shape, live: ModalLiveControl.init)
    }

    init(region: LoomDocumentModal.Region, isHeld: Bool, in target: NSView) {
        self.init(isHeld: isHeld, landsLive: region.landingLayer != nil, live: {
            region.landingLayer?().map { ModalLiveControl(layer: $0, host: region.view) }
        }, shape: {
            .init(rect: target.convert(region.rect, from: region.view), radius: region.cornerRadius, corners: LoomModalMorph.allCorners)
        })
    }
}

final class LoomModalStage {
    let window: NSWindow
    let parentView: NSView?
    var presents: ((NSWindow) -> Bool)?
    private(set) weak var held: NSView?
    private let source: (() -> NSView?)?
    private let region: (() -> LoomDocumentModal.Region?)?

    init(window: NSWindow, parentView: NSView?, source: (() -> NSView?)?, region: (() -> LoomDocumentModal.Region?)?) {
        self.window = window
        self.parentView = parentView
        self.source = source
        self.region = region
    }

    var hasSource: Bool { source != nil }
    var hasRegion: Bool { region != nil }
    var bounds: CGRect? { (parentView ?? window.contentView)?.bounds }
    var root: LoomHost { parentView ?? window.contentView! }

    func morphCandidate() -> NSView? {
        guard let source = source?(),
              ModalMorphSource.accepts(inWindow: source.window === window, held: source === held,
                                       hidden: source.isHiddenOrHasHiddenAncestor, bounds: source.bounds) else { return nil }
        return source
    }

    func morphRegionCandidate() -> LoomDocumentModal.Region? {
        guard let region = region?(),
              ModalMorphSource.accepts(inWindow: region.view.window === window,
                                       hidden: region.view.isHiddenOrHasHiddenAncestor, bounds: region.rect) else { return nil }
        return region
    }

    func hold(_ view: NSView) -> () -> Void {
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

    func focus(_ target: LoomFocusTarget?) { window.makeFirstResponder(target as? NSResponder) }

    func rect(fromScreen rect: CGRect, in view: NSView) -> CGRect { view.convert(window.convertFromScreen(rect), from: nil) }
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

extension LoomHostWindow {
    var isComposing: Bool { (self as? NSWindow)?.isComposingText == true }
}

extension LoomDocumentModalView {
    func takeOver(_ content: NSView) -> CGRect {
        let frame = content.convert(content.bounds, to: view)
        view.addSubview(content)
        content.frame = frame
        return frame
    }

    func layerRect(_ rect: CGRect) -> CGRect { view.convertToLayer(rect) }
    func layerRect(_ rect: CGRect, of source: NSView) -> CGRect { layerRect(source.convert(rect, to: view)) }
}

public protocol LoomDocumentModalContent: AnyObject {
    var view: NSView { get }
    var modalFrame: NSRect { get set }
    var modalSize: NSSize { get }
    var modalTraits: LoomDocumentModal.Traits { get }
    var modalCornerRadius: CGFloat { get }
    var modalBackgroundColor: CGColor? { get }
    func modalChrome(bounds: NSSize) -> LoomDocumentModal.Chrome
    func modalAttach(_ modal: LoomDocumentModal?, window: LoomHostWindow)
    func modalLoad()
    func modalWhenReady(_ ready: @escaping () -> Void) -> () -> Void
    func modalWillAppear()
    func modalDidAppear(_ animated: Bool)
    func modalWillDisappear()
    func modalDidDisappear()
    func modalMeasure(_ size: NSSize)
    func modalLayout(_ frame: NSRect, duration: Double?, curve: String)
    func modalDidResize(_ size: NSSize, animated: Bool)
    func modalPerform(_ action: String, _ arguments: [Value], in modal: LoomDocumentModal) -> LoomDocumentModal.KeyResult?
    func modalFirstResponder() -> LoomFocusTarget?
}

extension LoomDocumentModal {
    public struct Chrome {
        public var document: Document
        public var state: [String: Value]
        public var context: LoomUIContext
        public var images: [String: CGImage]
        public var footerView: NSView?

        public init(document: Document, state: [String: Value], context: LoomUIContext, images: [String: CGImage] = [:], footerView: NSView? = nil) {
            self.document = document
            self.state = state
            self.context = context
            self.images = images
            self.footerView = footerView
        }
    }

    public struct Bindings: ModalInputHandlers {
        public var responder: (() -> NSResponder?)?
        public var any: (() -> KeyResult)?
        public var escape: (() -> KeyResult)?
        public var enter: (() -> KeyResult)?
        public var pointer: (() -> KeyResult)?
        public var closingPress: (() -> Void)?

        public init(responder: (() -> NSResponder?)? = nil, any: (() -> KeyResult)? = nil, escape: (() -> KeyResult)? = nil, enter: (() -> KeyResult)? = nil, pointer: (() -> KeyResult)? = nil, closingPress: (() -> Void)? = nil) {
            self.responder = responder
            self.any = any
            self.escape = escape
            self.enter = enter
            self.pointer = pointer
            self.closingPress = closingPress
        }
    }

    public struct Region {
        public let view: NSView
        public let rect: NSRect
        public let cornerRadius: CGFloat
        public let onHold: ((Bool) -> Void)?
        public let landingLayer: (() -> CALayer?)?

        public init(view: NSView, rect: NSRect, cornerRadius: CGFloat = 0, onHold: ((Bool) -> Void)? = nil, landingLayer: (() -> CALayer?)? = nil) {
            self.view = view
            self.rect = rect
            self.cornerRadius = cornerRadius
            self.onHold = onHold
            self.landingLayer = landingLayer
        }
    }

    public enum Dismissal: Equatable {
        case common
        case noMorph
        case noneDelayed(duration: CGFloat)
        case animateBackground
        case scaleToRect(NSRect, NSView)
        case scaleLayerToRect(NSRect, CALayer, NSView, NSRect)
    }

    public struct MorphRequest {
        public var opening: Bool
        public var host: NSView
        public var liveContent: NSView
        public var restore: (NSView) -> Void
        public var image: CGImage?
        public var background: CGColor?
        public var borderWidth: CGFloat
        public var borderColor: CGColor?
        public var cornerRadius: CGFloat
        public var controlCornerRadius: CGFloat
        public var controlCorners: CACornerMask
        public var control: NSRect
        public var modal: NSRect
        public var liveControl: (layer: CALayer, host: NSView)?
        public var startingFrame: NSRect?
        public var completion: () -> Void
    }

    public struct Host {
        public var bind: (NSWindow, NSObject, Bindings, LoomDocumentModalContent) -> Void
        public var unbind: (NSWindow, NSObject) -> Void
        public var inset: (NSWindow) -> CGFloat
        public var reduceMotion: () -> Bool
        public var morph: (MorphRequest) -> LoomDocumentModalMorphing?
        public var controlImage: (NSView, NSRect?) -> CGImage?
        public var displayedBounds: (NSView) -> NSRect
        public var controlShape: (NSView) -> (radius: CGFloat, corners: CACornerMask)
        public var hold: (NSView) -> () -> Void
        public var snapshot: () -> (image: CGImage, screenRect: CGRect)?
        public var overlayRoot: (NSView) -> Bool
        public var floatsAbove: (NSView) -> Bool
        public var arrowCursor: () -> Void
        public var prepare: ([NSView], () -> Void) -> () -> Void

        public init() {
            bind = LoomDocumentModal.monitorKeys
            unbind = LoomDocumentModal.removeMonitor
            inset = { _ in 0 }
            reduceMotion = { LoomModalMorph.reduceMotion() }
            morph = LoomDocumentModal.engineMorph
            controlImage = { view, rect in rect.map { LoomModalMorph.controlImage(view, rect: $0) } ?? LoomModalMorph.controlImage(view) }
            displayedBounds = LoomModalMorph.displayedBounds
            controlShape = LoomModalView.controlShape
            hold = LoomDocumentModal.hideSource
            snapshot = { LoomModalMorphContext.consumeSnapshot().map { ($0.image, $0.screenRect) } }
            overlayRoot = LoomModalView.isOverlayRoot
            floatsAbove = { LoomModalView.floatsAboveModals($0) }
            arrowCursor = { NSCursor.arrow.set() }
            prepare = LoomModalView.prepare
        }
    }

    public convenience init(content: LoomDocumentModalContent, window: NSWindow, animated: Bool = true, isOverlay: Bool = false, appear: LoomModalView.Appear = .bottomToCenter, parentView: NSView? = nil, morphSource: (() -> NSView?)? = nil, morphSnapshot: (image: CGImage, screenRect: CGRect)? = nil, morphRegion: (() -> Region?)? = nil, hostState: AnyObject? = nil) {
        self.init(content: content, stage: LoomModalStage(window: window, parentView: parentView, source: morphSource, region: morphRegion),
                  animated: animated, isOverlay: isOverlay, appear: appear, morphSnapshot: morphSnapshot, hostState: hostState)
    }

    public var presentingWindow: NSWindow { stage.window }
    public var parentView: NSView? { stage.parentView }
    public var containerView: NSView { rootView.containerHost }

    public var presents: ((NSWindow) -> Bool)? {
        get { stage.presents }
        set { stage.presents = newValue }
    }

    public func isPresented(in window: NSWindow) -> Bool {
        presentingWindow === window || presents?(window) == true
    }

    public static func isOverlayRoot(_ view: NSView) -> Bool {
        ((view as? LoomNativeContainerView)?.surface as? LoomDocumentModalView)?.isOverlay == true
    }

    public static func accessibilityChildren(of view: NSView) -> [NSView]? {
        let subviews = view.subviews
        for modal in presented.reversed() where modal.parentView == nil && modal.presentingWindow.contentView === view {
            let root = modal.rootView
            if let visible = accessibilityChildren(in: subviews, root: root.view, passive: root.isPassivePreview,
                                                   hidden: root.view.isHidden, content: modal.content?.view) {
                return visible
            }
        }
        return nil
    }
}

extension LoomDocumentModal.Bindings {
    mutating func respond(with content: LoomDocumentModalContent) {
        responder = { [weak content] in content?.modalFirstResponder() as? NSResponder }
    }
}
