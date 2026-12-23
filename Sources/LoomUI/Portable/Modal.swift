import Foundation
import LoomCore

#if LOOM_PORTABLE
public enum LoomModalView {}
#endif

public protocol LoomMorphHoldObserving: AnyObject {
    func morphHoldDidChange(_ isHeld: Bool)
}

public protocol LoomFloatingAboveModals: AnyObject {}

public protocol LoomDocumentModalMorphing: AnyObject {
    var isOpening: Bool { get }
    var presentedOpeningFrame: CGRect? { get }
    func retarget(to modal: CGRect, contentSize: CGSize)
    func cancel()
}

extension LoomModalView {
    public typealias Appear = LoomModalAppear

    public struct Options: OptionSet {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let overlay = Options(rawValue: 1)
        public static let contentBelowBackground = Options(rawValue: 2)
        public static let redirectMouseAfterClosing = Options(rawValue: 4)
        public static let preserveFocus = Options(rawValue: 8)
    }

    public enum SheetEdge: String {
        case top, bottom, center
    }
}

struct ModalTraits: Equatable {
    var options: LoomModalView.Options = []
    var fullScreen = false
    var visualEffect = false
    var bordered = false
    var closable = true
    var dimAlpha: CGFloat?
    var sheet: LoomModalView.SheetEdge?
    var anchored = false
    var transient = true

    var isOverlay: Bool { options.contains(.overlay) }
    var contentBelow: Bool { options.contains(.contentBelowBackground) }
    var redirectsMouse: Bool { options.contains(.redirectMouseAfterClosing) }
    var preservesFocus: Bool { options.contains(.preserveFocus) }
    var passive: Bool { ModalInteractionPolicy.passive(preserveFocus: preservesFocus) }
    var blocksScroll: Bool { ModalInteractionPolicy.blocksScroll(redirectsMouse: redirectsMouse) }

    mutating func normalize() -> Bool {
        let normalized = ModalInteractionPolicy.normalizedPresentation(visualEffect: visualEffect, contentBelow: contentBelow, redirectsMouse: redirectsMouse, preserveFocus: passive)
        visualEffect = normalized.visualEffect
        if !normalized.contentBelow { options.remove(.contentBelowBackground) }
        if !normalized.redirectsMouse { options.remove(.redirectMouseAfterClosing) }
        if LoomModalViewPlan.shouldStripBorder(fullScreen: fullScreen, contentBelowBackground: contentBelow) { bordered = false }
        return normalized.releasesPointerLock
    }

    func containerSize(for content: CGSize, in bounds: CGSize) -> CGSize {
        fullScreen ? bounds : ModalContainerLayout.containerSize(content, bordered: bordered)
    }
}

protocol ModalSurface: ModalHeldSource {
    associatedtype Window: AnyObject
    var window: Window? { get }
    var frame: CGRect { get set }
    var bounds: CGRect { get }
    var isHiddenOrHasHiddenAncestor: Bool { get }
    func setFrameOrigin(_ origin: CGPoint)
    func setFrameSize(_ size: CGSize)
    func removeFromSuperview()
}

extension ModalSurface {
    var hasLayer: Bool { heldOpacity != nil }

    func offersMorph(in window: Window?, isHeld: Bool = false) -> Bool {
        ModalMorphSource.accepts(inWindow: self.window === window, held: isHeld, hidden: isHiddenOrHasHiddenAncestor, bounds: bounds)
    }
}

struct ModalMorphFlight<Picture, Corners, Live> {
    enum Direction {
        case opening
        case closing(startingFrame: CGRect?)
    }

    let direction: Direction
    let image: Picture?
    let control: ModalMorphOrigin<Picture, Corners, Live>.Shape
    let live: Live?
}

struct ModalPresentation<View: ModalSurface, Picture> {
    var traits: ModalTraits
    var appear: LoomModalAppear = .bottomToCenter
    var animated = true
    var key: String?
    var source: (() -> View?)?
    var snapshot: (image: Picture, screenRect: CGRect)?

    func growsFromSnapshot(reducesMotion: @autoclosure () -> Bool) -> Bool {
        ModalOpening.growsFromSnapshot(rises: appear == .bottomToCenter, animated: animated, fullScreen: traits.fullScreen,
                                       contentBelow: traits.contentBelow, reducesMotion: reducesMotion())
    }
}

struct ModalState<View: ModalSurface, Picture, Corners, Live> {
    let traits: ModalTraits
    let hold = ModalSourceHold<View>()
    fileprivate(set) var isClosing = false
    fileprivate(set) var key: String?
    fileprivate(set) var contentSize: CGSize
    fileprivate(set) var footer: View?
    fileprivate(set) var footerHeight: CGFloat = 0
    fileprivate(set) var morph: LoomDocumentModalMorphing?
    fileprivate var outsidePress = ModalOutsidePress()
    fileprivate var origin = ModalMorphOrigin<Picture, Corners, Live>()
    fileprivate var source: (() -> View?)?
    fileprivate weak var preparedSource: View?
    fileprivate var preparedPicture: Picture?
    fileprivate var animated = false
    fileprivate var releaseInput: (() -> Void)?
    fileprivate var releaseWindow: (() -> Void)?

    init(traits: ModalTraits, size: CGSize) {
        self.traits = traits
        contentSize = ModalContainerLayout.contentSize(size)
    }
}

protocol ModalHost: ModalDismissing where Window == View.Window {
    associatedtype View: ModalSurface
    associatedtype Picture
    associatedtype Corners
    associatedtype Live

    static var stack: ModalStack<Self> { get set }
    static var reduceMotion: () -> Bool { get }
    static var reduceMorph: () -> Bool { get }
    static var floatsAboveModals: (View) -> Bool { get }
    static var isExternalOverlayRoot: ((View) -> Bool)? { get }
    static var allCorners: Corners { get }
    static var currentSource: (() -> View?)? { get }
    static func takeOwner() -> View?
    static func takeSnapshot() -> (image: Picture, screenRect: CGRect)?
    static func releasePointerLock()
    static func commit()
    static func parent(of view: View) -> View?
    static func children(of view: View) -> [View]
    static func insert(_ view: View, into parent: View, below sibling: View?)
    static func insert(_ view: View, into parent: View, above sibling: View)
    static func convert(_ rect: CGRect, from source: View, to target: View) -> CGRect
    static func convert(screen rect: CGRect, in window: Window, to target: View) -> CGRect
    static func displayedBounds(of view: View) -> CGRect
    static func picture(of view: View) -> Picture?
    static func outline(of view: View) -> (radius: CGFloat, corners: Corners)
    static func landsLive(_ view: View) -> Bool
    static func play(_ animation: ModalLayerAnimation, on view: View?, holds: Bool, completion: (() -> Void)?)
    static func change(_ view: View, to frame: CGRect, duration: Double?)

    var state: ModalState<View, Picture, Corners, Live> { get set }
    var overlayPresentation: Overlay? { get set }
    var view: View { get }
    var root: View { get }
    var effect: View? { get }
    var containerView: View { get }
    var clip: View { get }
    var content: View { get }
    var isComposingText: Bool { get }
    var onBackgroundClick: (() -> Void)? { get }
    var onPopoverKey: ((UInt16) -> Bool)? { get }
    var onEscape: (() -> Bool)? { get }
    var onAppear: (() -> Void)? { get }
    var onDisappear: (() -> Void)? { get }
    var onParentResize: ((CGSize) -> Void)? { get }

    func anchorFrame(for size: CGSize) -> CGRect?
    func detachAnchor()
    func changeBorder(to size: CGSize, duration: Double?)
    func insetContent(by footerHeight: CGFloat)
    func growContainer()
    func paintDim(visible: Bool, handover: ModalDimHandover?, duration: Double)
    func clearDim(duration: Double)
    func control(for source: View, isHeld: Bool) -> ModalMorphOrigin<Picture, Corners, Live>.Control
    func morph(_ flight: ModalMorphFlight<Picture, Corners, Live>, completion: @escaping () -> Void) -> LoomDocumentModalMorphing?
    func observeClosing(of window: Window, _ action: @escaping () -> Void) -> () -> Void
    func bindEscape(in window: Window, _ action: @escaping () -> Void) -> (() -> Void)?
    func monitorInput(presses: Bool, _ consumes: @escaping (UInt16?) -> Bool) -> () -> Void
}

extension ModalHost {
    var traits: ModalTraits { state.traits }
    var isClosable: Bool { traits.closable }
    var isAttached: Bool { Self.parent(of: view) != nil }
    var isShown: Bool { LoomModalViewPlan.isPresented(hasSuperview: isAttached, isClosing: isClosing) }
    var blocksInput: Bool { ModalInteractionPolicy.blocksInput(isClosing: isClosing, preserveFocus: traits.preservesFocus) }
    var isTop: Bool { Self.stack.receivesInput(self) }

    var dimAlpha: CGFloat? {
        guard let alpha = traits.dimAlpha, ModalInteractionPolicy.showsDim(fullScreen: traits.fullScreen, hasEffect: effect != nil, hasSuperview: isAttached, alpha: Double(alpha)) else { return nil }
        return alpha
    }

    static func isRootOfOverlay(_ view: View) -> Bool {
        stack.contains { $0.traits.isOverlay && $0.root === view }
    }

    static func present(_ presentation: ModalPresentation<View, Picture>, in parent: View, overlay: Overlay?, make: (ModalTraits) -> Self) -> Self {
        var presentation = presentation
        if presentation.traits.normalize() { releasePointerLock() }
        for modal in stack.replaced(by: presentation.key, in: parent.window, overlay: overlay) { modal.dismiss() }
        let traits = presentation.traits
        let start = ModalMorphStart(
            source: presentation.source,
            snapshot: presentation.snapshot,
            searches: !traits.passive && !traits.anchored,
            current: currentSource,
            owner: takeOwner().map { owner in { [weak owner] in owner } },
            pending: presentation.growsFromSnapshot(reducesMotion: reduceMotion() || reduceMorph()) ? takeSnapshot() : nil
        )
        presentation.source = start.source
        presentation.snapshot = start.snapshot
        let prepared = traits.contentBelow ? nil : start.source.flatMap { preparePicture($0, for: presentation, in: parent.window) }
        let modal = make(traits)
        modal.state.key = presentation.key
        modal.overlayPresentation = overlay
        modal.state.source = start.source
        modal.state.preparedSource = prepared?.source
        modal.state.preparedPicture = prepared?.picture
        modal.state.animated = presentation.animated
        modal.show(presentation, in: parent)
        return modal
    }

    private static func preparePicture(_ source: () -> View?, for presentation: ModalPresentation<View, Picture>, in window: Window?) -> (source: View, picture: Picture)? {
        guard presentation.animated, !reduceMotion(), !reduceMorph(), !presentation.traits.fullScreen, let window else { return nil }
        guard let view = source(), view.offersMorph(in: window) else { return nil }
        commit()
        return picture(of: view).map { (view, $0) }
    }

    private func show(_ presentation: ModalPresentation<View, Picture>, in parent: View) {
        let window = parent.window
        let animated = presentation.animated
        let dimmedBelow = Self.stack.dimOwner(in: window, except: self)
        Self.stack.push(self)
        let root = self.root
        root.heldOpacity = 0
        attach(to: parent)
        if traits.anchored || traits.sheet != nil {
            center()
            guard !isClosing else { return }
        }
        Self.commit()
        let source = morphCandidate()
        if let source {
            openMorph(from: source)
        } else if let snapshot = presentation.snapshot, presentation.growsFromSnapshot(reducesMotion: Self.reduceMotion() || Self.reduceMorph()), let window {
            fly(.init(direction: .opening, image: snapshot.image,
                      control: .init(rect: Self.convert(screen: snapshot.screenRect, in: window, to: view), radius: 0, corners: Self.allCorners), live: nil))
        } else if animated, !Self.reduceMotion() {
            let entrance = ModalEntrance(presentation.appear, to: containerView.frame, fullScreen: traits.fullScreen)
            for animation in entrance.container { Self.play(animation, on: containerView, holds: false, completion: nil) }
            if let animation = entrance.effect { Self.play(animation, on: effect, holds: false, completion: nil) }
            if entrance.grows { growContainer() }
        }
        if dimAlpha != nil {
            dimmedBelow?.setDim(visible: false, against: self, duration: animated ? 0.15 : 0)
        }
        if animated, view.hasLayer {
            Self.play(ModalEntrance.backdrop, on: view, holds: false) { [weak self] in self?.onAppear?() }
        } else {
            onAppear?()
        }
        if traits.contentBelow {
            if animated, !Self.reduceMotion() { Self.play(ModalEntrance.contentBelow, on: content, holds: false, completion: nil) }
            content.heldOpacity = 1
        }
        root.heldOpacity = 1
        if state.morph != nil, let source { state.hold.hold(source) }
        installEventHandlers()
    }

    private func attach(to parent: View) {
        let below = modalInsertionAnchor(
            isOverlay: traits.isOverlay, subviews: { Self.children(of: parent) },
            isOverlayRoot: Self.isRootOfOverlay, isExternalOverlayRoot: { Self.isExternalOverlayRoot?($0) == true },
            floatsAbove: Self.floatsAboveModals
        )
        guard traits.contentBelow else { return Self.insert(root, into: parent, below: below) }
        content.heldOpacity = 0
        if traits.isOverlay {
            Self.insert(root, into: parent, below: nil)
            Self.insert(content, into: parent, below: nil)
        } else {
            Self.insert(content, into: parent, below: below)
            Self.insert(root, into: parent, above: content)
        }
        centerContentBelow()
    }

    private func centerContentBelow() {
        guard traits.contentBelow, let parent = Self.parent(of: content) else { return }
        content.setFrameOrigin(ModalContainerLayout.centered(content.frame.size, in: parent.bounds.size).origin)
    }

    func center() {
        centerContentBelow()
        switch ModalInteractionPolicy.centerBranch(fullScreen: traits.fullScreen, contentBelow: traits.contentBelow, hasSheet: traits.sheet != nil, hasAnchor: traits.anchored) {
        case .anchored:
            if isAttached { resizeContent(to: state.contentSize, animated: false) }
        case .fullScreen:
            containerView.frame = view.bounds
            clip.frame = ModalContainerLayout.clip(in: view.bounds.size, bordered: traits.bordered)
            content.frame = clip.bounds
            placeFooter()
        case .centered:
            containerView.setFrameOrigin(ModalContainerLayout.centered(containerView.frame.size, in: view.bounds.size).origin)
        }
    }

    func parentDidResize(from previous: CGSize) {
        if ModalInteractionPolicy.resizeBranch(hasAnchor: traits.anchored) { refreshAnchor(settled: false) } else { center() }
        let size = view.bounds.size
        if size != previous { onParentResize?(size) }
    }

    func refreshAnchor(settled: Bool = true) {
        guard isShown, traits.anchored else { return }
        if settled || anchorFrame(for: ModalContainerLayout.containerSize(state.contentSize, bordered: traits.bordered)) != nil {
            resizeContent(to: state.contentSize, animated: false)
        } else {
            DispatchQueue.main.async { [weak self] in self?.refreshAnchor() }
        }
    }

    func resizeContent(to size: CGSize, animated: Bool) {
        guard !traits.fullScreen else { return }
        state.contentSize = ModalContainerLayout.contentSize(size)
        if traits.contentBelow {
            content.setFrameSize(state.contentSize)
            centerContentBelow()
            return
        }
        let morphing = state.morph?.isOpening == true
        let resize = ModalResize(content: state.contentSize, bordered: traits.bordered, footerHeight: state.footerHeight,
                                 place: traits.anchored ? .anchored : traits.sheet.map { .sheet(edge: $0.rawValue) } ?? .centered)
        switch resize.outcome(from: containerView.frame, in: view.bounds.size, animated: animated, morphing: morphing, anchor: anchorFrame) {
        case .dismiss:
            dismiss(.after(0))
        case .keep:
            break
        case let .move(layout, duration):
            Self.change(containerView, to: layout.container, duration: duration)
            Self.change(clip, to: layout.clip, duration: duration)
            if traits.bordered { changeBorder(to: layout.container.size, duration: duration) }
            Self.change(content, to: layout.content, duration: duration)
            place(footer: layout.footer, duration: duration)
            if morphing { state.morph?.retarget(to: layout.container, contentSize: layout.clip.size) }
        }
    }

    func replaceFooter(with footer: View?, height: CGFloat) {
        let current = state.footer
        guard let height = ModalInteractionPolicy.footerHeight(contentBelow: traits.contentBelow, isClosing: isClosing, height: Double(height), sameAsContent: footer === content, isSameOrDetached: footer === current || footer.flatMap(Self.parent) == nil) else { return }
        if current !== footer {
            current?.removeFromSuperview()
            state.footer = footer
            if let footer { Self.insert(footer, into: clip, above: content) }
        }
        state.footerHeight = footer == nil ? 0 : CGFloat(height)
        placeFooter()
    }

    private func placeFooter() {
        place(footer: ModalContainerLayout.footer(state.footerHeight, in: clip.bounds.size), duration: nil)
    }

    private func place(footer frame: CGRect, duration: Double?) {
        if let footer = state.footer { Self.change(footer, to: frame, duration: duration) }
        insetContent(by: frame.size.height)
    }

    private func setDim(visible: Bool, against other: Self, duration: Double) {
        guard let alpha = dimAlpha, view.hasLayer else { return }
        let handover = duration > 0 ? other.dimAlpha.map { ModalDimHandover(of: alpha, against: $0, showing: visible) } : nil
        paintDim(visible: visible, handover: handover, duration: duration)
    }

    private func morphCandidate() -> View? {
        guard state.animated, let source = state.source, !traits.contentBelow, !Self.reduceMotion(), !Self.reduceMorph(), !traits.fullScreen else { return nil }
        guard let view = source(), view.offersMorph(in: window, isHeld: view === state.hold.source) else { return nil }
        return view
    }

    private func openMorph(from source: View) {
        let rect = Self.convert(source.bounds, from: source, to: view)
        let displayed = Self.convert(Self.displayedBounds(of: source), from: source, to: view)
        let picture = source === state.preparedSource ? state.preparedPicture : Self.picture(of: source)
        state.preparedSource = nil
        state.preparedPicture = nil
        let outline = Self.outline(of: source)
        state.origin.opened(from: .init(rect: rect, radius: outline.radius, corners: outline.corners), image: picture, landsLive: Self.landsLive(source))
        fly(.init(direction: .opening, image: picture, control: .init(rect: displayed, radius: outline.radius, corners: outline.corners), live: nil))
    }

    private func fly(_ flight: ModalMorphFlight<Picture, Corners, Live>) {
        state.morph = morph(flight) { [weak self] in self?.state.morph = nil }
    }

    func reattachClip() {
        clip.frame = ModalContainerLayout.clip(in: containerView.bounds.size, bordered: traits.bordered)
        Self.insert(clip, into: containerView, below: nil)
    }

    private func closeMorph(finish: @escaping () -> Void) -> Bool {
        let control = morphCandidate().map { self.control(for: $0, isHeld: $0 === state.hold.source) }
        guard let landing = state.origin.landing(on: control, container: clip.frame), view.hasLayer else { return false }
        let closing = ModalMorphClosing(landsLive: landing.live != nil)
        if let duration = closing.dimDuration { clearDim(duration: duration) }
        let starting = closing.startsWhereOpeningIs ? state.morph?.presentedOpeningFrame : nil
        state.morph?.cancel()
        let root = self.root
        state.morph = morph(.init(direction: .closing(startingFrame: starting), image: landing.image, control: landing.shape, live: landing.live)) { [weak self, weak root] in
            guard let duration = closing.fadeDuration else {
                self?.state.morph?.cancel()
                self?.state.morph = nil
                finish()
                return
            }
            self?.state.morph = nil
            self?.state.hold.release()
            guard let root, root.hasLayer else { return finish() }
            Self.play(.fade(from: 1, to: 0, duration: duration), on: root, holds: true, completion: finish)
        }
        return true
    }

    func dismiss(_ request: ModalClosing.Request = .common, flying: View? = nil, completion: (() -> Void)? = nil) {
        guard ModalInteractionPolicy.canStartClose(isClosing: isClosing) else { return }
        let window = self.window
        let wasDimOwner = Self.stack.dimOwner(in: window) === self
        state.isClosing = true
        if traits.anchored { detachAnchor() }
        removeEventHandlers()
        Self.stack.remove(self)
        if wasDimOwner, let below = Self.stack.dimOwner(in: window, except: self) {
            below.setDim(visible: true, against: self, duration: ModalInteractionPolicy.dimReturnDuration(isNoneDelayed: request.skipsMotion))
        }
        let root = self.root
        let below = traits.contentBelow ? content : nil
        let finish: () -> Void = { [weak self, weak root, weak below] in
            defer { completion?() }
            guard let self else { return }
            root?.removeFromSuperview()
            below?.removeFromSuperview()
            self.finishClosing()
        }
        if ModalInteractionPolicy.shouldTryCloseMorph(isCommon: request == .common), closeMorph(finish: finish) { return }
        if let held = state.hold.source, Self.landsLive(held) {
            state.morph?.cancel()
            state.morph = nil
        }
        state.hold.release()
        switch ModalClosing(request, hasLayer: root.hasLayer) {
        case .now:
            finish()
        case let .later(delay):
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: finish)
        case let .fade(flight):
            if let below { Self.play(ModalExit.fade, on: below, holds: true, completion: nil) }
            Self.play(ModalExit.fade, on: root, holds: true, completion: finish)
            guard let flight, let flying else { return }
            let start = Self.convert(flying.bounds, from: flying, to: root)
            Self.insert(flying, into: root, below: nil)
            for animation in ModalExit.flight(from: start, to: flight) { Self.play(animation, on: flying, holds: true, completion: nil) }
        }
    }

    private func finishClosing() {
        state.hold.release()
        if ModalClosing.dropsContent(anchored: traits.anchored, preservesFocus: traits.preservesFocus, isInside: Self.parent(of: content) === clip) {
            content.removeFromSuperview()
        }
        if let footer = state.footer {
            footer.removeFromSuperview()
            state.footer = nil
            insetContent(by: 0)
        }
        overlayPresentation = nil
        onDisappear?()
    }

    private func installEventHandlers() {
        let window = self.window
        let plan = ModalInteractionPolicy.eventBindingPlan(inputBound: state.releaseInput != nil, hasOverlayPresentation: overlayPresentation != nil, hasWindow: window != nil, passive: traits.passive, redirectsMouse: traits.redirectsMouse, anchored: traits.anchored)
        if plan.installWindowCloseObserver, let window {
            state.releaseWindow = observeClosing(of: window) { [weak self] in self?.dismiss(.after(0)) }
        }
        guard let mask = plan.localMonitorMask else { return }
        if plan.tryWindowEscapeHandler, let window, let release = bindEscape(in: window, { [weak self] in self?.handleEscape() }) {
            state.releaseInput = release
            return
        }
        state.releaseInput = monitorInput(presses: mask == .keyDownAndLeftMouseDown) { [weak self] key in self?.consumes(key) == true }
    }

    func removeEventHandlers() {
        let releases = [state.releaseInput, state.releaseWindow]
        state.releaseInput = nil
        state.releaseWindow = nil
        for release in releases { release?() }
    }

    private func consumes(_ key: UInt16?) -> Bool {
        guard let key else {
            dismiss()
            return false
        }
        return routeKey(key)
    }

    func routeKey(_ code: UInt16) -> Bool {
        let response = ModalKeyResponse(code, receives: isTop, dismissesOnAnyKey: traits.redirectsMouse,
                                        composing: isComposingText, handledByPopover: traits.anchored && onPopoverKey?(code) == true)
        switch response {
        case .dismiss: dismiss()
        case .escape: handleEscape()
        case .pass, .handled: break
        }
        return response.consumesKey
    }

    private func handleEscape() {
        guard onEscape?() != true, traits.closable else { return }
        dismiss()
    }

    func accepts(_ hit: View) -> Bool {
        LoomModalViewPlan.shouldPassThroughHit(blocksScroll: traits.blocksScroll, hitIsChrome: hit === view || hit === containerView || hit === clip)
    }

    func pointerExited(tracked: Bool) {
        if tracked, isTop { dismiss() }
    }

    func pressBegan(at point: CGPoint) {
        state.outsidePress.begin(!isClosing && traits.transient, at: point, bounds: view.bounds, container: containerView.frame)
    }

    func pressEnded(at point: CGPoint) {
        guard state.outsidePress.end(at: point, bounds: view.bounds, container: containerView.frame) else { return }
        if let onBackgroundClick {
            onBackgroundClick()
        } else if traits.closable {
            dismiss()
        }
    }
}
