#if os(macOS)
import LoomPlatform

extension LoomModalView {
    public struct WindowTarget {
        public let window: NSWindow
        public let parent: NSView?
        public let inset: CGFloat
        public let overlay: LoomModalOverlayPresentation?

        public init(window: NSWindow, parent: NSView?, inset: CGFloat, overlay: LoomModalOverlayPresentation?) {
            self.window = window
            self.parent = parent
            self.inset = inset
            self.overlay = overlay
        }
    }

    public static var windowRedirect: ((NSWindow) -> NSWindow)?
    public static var resolveWindowTarget: ((NSWindow) -> WindowTarget?)?

    public override var isFlipped: Bool { true }

    public override func isAccessibilityElement() -> Bool { false }

    public override func resizeSubviews(withOldSize oldSize: CGSize) {
        center()
        if bounds.size != oldSize { onParentResize?(bounds.size) }
    }

    @discardableResult
    public static func present(_ content: NSView, size: NSSize, in parent: NSView, style: Style = Style(), appear: Appear = .bottomToCenter, animated: Bool = true, key: String? = nil, morphFrom source: (() -> NSView?)? = nil, morphSnapshot: (image: CGImage, screenRect: CGRect)? = nil, options: Options = []) -> LoomModalView {
        present(content, size: size, in: parent, style: style, appear: appear, animated: animated, key: key, morphFrom: source, morphSnapshot: morphSnapshot, options: options, overlay: nil)
    }

    @discardableResult
    public static func present(_ content: NSView, size: NSSize, for window: NSWindow, style: Style = Style(), appear: Appear = .bottomToCenter, animated: Bool = true, key: String? = nil, morphFrom source: (() -> NSView?)? = nil, morphSnapshot: (image: CGImage, screenRect: CGRect)? = nil, options: Options = []) -> LoomModalView? {
        let target = resolveWindowTarget?(window) ?? defaultWindowTarget(for: window, inset: style.inset)
        guard let parent = target.parent ?? target.window.contentView else { return nil }
        var style = style
        style.inset = target.inset
        target.window.makeKeyAndOrderFront(nil)
        return present(content, size: size, in: parent, style: style, appear: appear, animated: animated, key: key, morphFrom: source, morphSnapshot: morphSnapshot, options: options, overlay: target.overlay)
    }

    private static func defaultWindowTarget(for window: NSWindow, inset: CGFloat) -> WindowTarget {
        let redirected = windowRedirect?(window) ?? window
        let overlay = LoomModalOverlayPresentation.resolve(for: redirected)
        let target = overlay?.window ?? redirected
        return WindowTarget(window: target, parent: parentViewRedirect?(target), inset: inset, overlay: overlay)
    }

    private static func present(_ content: NSView, size: NSSize, in parent: NSView, style: Style, appear: Appear, animated: Bool, key: String?, morphFrom source: (() -> NSView?)?, morphSnapshot: (image: CGImage, screenRect: CGRect)?, options: Options, overlay: LoomModalOverlayPresentation?) -> LoomModalView {
        LoomView.releaseActivePointerLock()
        if let key, overlay == nil {
            for modal in presented.compactMap(\.modal) where modal.key == key && modal.window === parent.window && modal.overlayPresentation == nil {
                modal.close()
            }
        }
        var source = source ?? (morphSnapshot == nil ? LoomModalMorphContext.current : nil)
        if source == nil, morphSnapshot == nil, let owner = LoomModalMorphContext.consumeOwner() {
            source = { [weak owner] in owner }
        }
        var snapshot = source == nil ? morphSnapshot : nil
        if source == nil, snapshot == nil, animated, appear == .bottomToCenter, !style.fullScreen, !options.contains(.contentBelowBackground), !LoomModalView.reduceMotion(), !LoomModalMorph.reduceMotion(), let pending = LoomModalMorphContext.consumeSnapshot() {
            snapshot = (pending.image, pending.screenRect)
        }
        let prepared = options.contains(.contentBelowBackground) ? nil : source.flatMap { LoomModalView.prepareMorphImage($0, parent: parent, animated: animated, style: style) }
        let modal = LoomModalView(content: content, size: size, parent: parent, style: style, options: options)
        modal.key = key
        modal.overlayPresentation = overlay
        modal.morphSource = source
        modal.preparedSource = prepared?.view
        modal.preparedImage = prepared?.image
        modal.morphSnapshot = snapshot
        modal.show(in: parent, appear: appear, animated: animated)
        return modal
    }

    public func isPresented(in window: NSWindow) -> Bool {
        self.window === window || overlayPresentation?.contains(window) == true
    }

    static func dismissAll(in presentation: LoomModalOverlayPresentation) {
        for modal in presented.compactMap(\.modal) where modal.overlayPresentation === presentation {
            modal.close(.noneDelayed(0))
        }
    }

    func installEventHandlers() {
        guard monitor == nil, removeWindowEscapeHandler == nil else { return }
        if overlayPresentation == nil, let window {
            windowCloseObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                self?.close(.noneDelayed(0))
            }
        }
        let redirect = options.contains(.redirectMouseAfterClosing)
        if !redirect, let window, let removeHandler = Self.installWindowEscapeHandler?(window, { [weak self] in
            self?.handleEscape()
        }) {
            removeWindowEscapeHandler = removeHandler
            return
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: redirect ? [.keyDown, .leftMouseDown] : .keyDown) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            if redirect {
                guard event.type == .leftMouseDown || self.isTop else { return event }
                self.close()
                return event
            }
            guard event.keyCode == 53, self.isTop else { return event }
            self.handleEscape()
            return nil
        }
    }

    func removeEventHandlers() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        removeWindowEscapeHandler?()
        removeWindowEscapeHandler = nil
        if let windowCloseObserver {
            NotificationCenter.default.removeObserver(windowCloseObserver)
            self.windowCloseObserver = nil
        }
    }

    public override func hitTest(_ point: CGPoint) -> NSView? {
        let hit = super.hitTest(point)
        guard options.contains(.redirectMouseAfterClosing) else { return hit }
        return hit === self || hit === container || hit === container.clip ? nil : hit
    }

    public override func scrollWheel(with event: NSEvent) {
        if options.contains(.redirectMouseAfterClosing) { super.scrollWheel(with: event) }
    }
    public override func mouseMoved(with event: NSEvent) {}
    public override func mouseEntered(with event: NSEvent) {}
    public override func mouseExited(with event: NSEvent) {}
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }

    public override func cursorUpdate(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    public override func mouseDown(with event: NSEvent) {
        if isControllerSurface {
            controllerPressWindowOrigin = window?.frame.origin
            if event.modifierFlags.contains(.control) {
                pressedOutside = false
                return
            }
        }
        pressedOutside = !isClosing && outside(event)
    }

    public override func mouseUp(with event: NSEvent) {
        defer {
            pressedOutside = false
            controllerPressWindowOrigin = nil
        }
        if isControllerSurface {
            guard !event.modifierFlags.contains(.control) else { return }
            if let controllerPressWindowOrigin, let window, controllerPressWindowOrigin != window.frame.origin { return }
        }
        guard pressedOutside, outside(event, requiresBackground: !isControllerSurface) else { return }
        if let onBackgroundClick {
            onBackgroundClick()
        } else if style.closable {
            close()
        }
    }

    public override func rightMouseDown(with event: NSEvent) {
        if !isControllerSurface { super.rightMouseDown(with: event) }
    }

    public override func rightMouseUp(with event: NSEvent) {
        if !isControllerSurface { super.rightMouseUp(with: event) }
    }

    typealias EffectView = NSVisualEffectView

    static func makeEffect(frame: CGRect) -> NSVisualEffectView {
        let effect = NSVisualEffectView(frame: frame)
        effect.material = NSVisualEffectView.Material(rawValue: LoomMaterialTemplates.ultraDarkRaw) ?? .titlebar
        effect.blendingMode = .withinWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.autoresizingMask = [.width, .height]
        return effect
    }

    func embed(in effect: NSVisualEffectView) {
        effect.addSubview(self)
    }

    func configureView() {
        layerContentsRedrawPolicy = .never
    }

    func didFinishClosing() {
        overlayPresentation = nil
    }
}
#endif
