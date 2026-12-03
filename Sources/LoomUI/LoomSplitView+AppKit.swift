#if os(macOS)
import LoomPlatform

extension LoomSplitSidebarSide {
    public func isRight(in direction: NSUserInterfaceLayoutDirection) -> Bool {
        (self == .trailing) != (direction == .rightToLeft)
    }
}

public protocol LoomSplitViewDelegate: AnyObject {
    func splitViewDidNeedSwapToLayout(state: LoomSplitState)
    func splitViewIsCanMinimisize() -> Bool
    func splitViewShouldResize(at point: CGPoint)
    func splitResizeCursor(at point: CGPoint) -> NSCursor?
    func splitViewDidEndResize()
}

public extension LoomSplitViewDelegate {
    func splitViewIsCanMinimisize() -> Bool { false }
    func splitViewShouldResize(at point: CGPoint) {}
    func splitResizeCursor(at point: CGPoint) -> NSCursor? { nil }
    func splitViewDidEndResize() {}
}

extension LoomSplitBackdrop {
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        pressed = true
    }

    override func mouseUp(with event: NSEvent) {
        release(at: convert(event.locationInWindow, from: nil))
    }
}

extension LoomSplitView {
    typealias HandleTracking = NSTrackingArea

    struct WeakLiveResizeView {
        weak var view: LoomView?
    }

    static var systemReducesMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    public override var isFlipped: Bool { true }

    public override func setFrameSize(_ newSize: CGSize) {
        super.setFrameSize(CGSize(width: Swift.max(0, newSize.width), height: Swift.max(0, newSize.height)))
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if isAnimating {
            LoomSplitTicker.shared.refresh()
        }
    }

    public override func layout() {
        super.layout()
        layoutPanes()
    }

    func isShowing(in window: NSWindow) -> Bool {
        window.occlusionState.contains(.visible) && !window.isMiniaturized
    }

    func setSubviewOrder(_ ordered: [NSView]) {
        subviews = ordered
    }

    public override func accessibilityChildren() -> [Any]? {
        NSAccessibility.unignoredChildren(from: accessibilityOrder)
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        refreshHandleTracking()
    }

    func refreshHandleTracking() {
        let rect = handleActive && window != nil ? handleFrame : .zero
        if let tracking = handleTracking {
            if tracking.rect == rect { return }
            removeTrackingArea(tracking)
            handleTracking = nil
        }
        guard rect.width > 0, rect.height > 0 else { return }
        let area = NSTrackingArea(rect: rect, options: [.cursorUpdate, .mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .assumeInside], owner: self, userInfo: nil)
        handleTracking = area
        addTrackingArea(area)
    }

    public override func hitTest(_ point: CGPoint) -> NSView? {
        if handleActive, !isHidden, let superview, inHandle(convert(point, from: superview)) {
            return self
        }
        return super.hitTest(point)
    }

    public override var mouseDownCanMoveWindow: Bool {
        if let window, inHandle(convert(window.mouseLocationOutsideOfEventStream, from: nil)) {
            return false
        }
        return super.mouseDownCanMoveWindow
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        if let event, inHandle(convert(event.locationInWindow, from: nil)) {
            return true
        }
        return super.acceptsFirstMouse(for: event)
    }

    private var mouseInHandle: Bool {
        guard let window, let content = window.contentView else { return false }
        let point = window.mouseLocationOutsideOfEventStream
        return inHandle(convert(point, from: nil)) && content.hitTest(point) === self
    }

    private func checkCursor() {
        guard delegate?.splitViewIsCanMinimisize() == true else { return }
        if mouseInHandle || (NSEvent.pressedMouseButtons & 1) != 0 {
            let point = sidebarResizePoint(CGPoint(x: handleFrame.midX, y: handleFrame.midY))
            if let cursor = delegate?.splitResizeCursor(at: point) {
                cursor.set()
            } else if state == .minimisize {
                (sidebarSide == .trailing ? NSCursor.resizeLeft : .resizeRight).set()
            } else {
                (sidebarSide == .trailing ? NSCursor.resizeRight : .resizeLeft).set()
            }
        } else {
            NSCursor.arrow.set()
        }
    }

    private func fromHandleArea(_ event: NSEvent) -> Bool {
        guard let tracking = handleTracking else { return false }
        return event.trackingArea === tracking
    }

    public override func mouseEntered(with event: NSEvent) {
        if fromHandleArea(event) { checkCursor() } else { super.mouseEntered(with: event) }
    }

    public override func mouseExited(with event: NSEvent) {
        if fromHandleArea(event) { checkCursor() } else { super.mouseExited(with: event) }
    }

    public override func cursorUpdate(with event: NSEvent) {
        if fromHandleArea(event) {
            checkCursor()
        } else {
            super.cursorUpdate(with: event)
        }
    }

    public override func mouseMoved(with event: NSEvent) {
        if handleTracking != nil, inHandle(convert(event.locationInWindow, from: nil)) {
            checkCursor()
        } else {
            super.mouseMoved(with: event)
        }
    }

    public override func mouseDown(with event: NSEvent) {
        guard inHandle(convert(event.locationInWindow, from: nil)) else {
            super.mouseDown(with: event)
            return
        }
        endHandleLiveResize()
        handleDown = true
    }

    private func beginHandleLiveResize() {
        guard handleLiveResize == nil, window?.inLiveResize != true else { return }
        var views: [WeakLiveResizeView] = []
        func collect(_ view: NSView) {
            for subview in view.subviews {
                if let loom = subview as? LoomView { views.append(WeakLiveResizeView(view: loom)) }
                collect(subview)
            }
        }
        collect(self)
        handleLiveResize = views
        for entry in views { entry.view?.viewWillStartLiveResize() }
    }

    private func endHandleLiveResize() {
        guard let views = handleLiveResize else { return }
        handleLiveResize = nil
        for entry in views { entry.view?.viewDidEndLiveResize() }
    }

    public override func mouseDragged(with event: NSEvent) {
        guard handleDown else {
            super.mouseDragged(with: event)
            return
        }
        guard delegate?.splitViewIsCanMinimisize() == true else { return }
        checkCursor()
        let current = convert(event.locationInWindow, from: nil)
        guard passesDragThreshold(current) else { return }
        beginHandleLiveResize()
        resizeSidebar(to: current)
    }

    public override func rightMouseUp(with event: NSEvent) {
        super.rightMouseUp(with: event)
        resetHandleDrag()
    }

    public override func mouseUp(with event: NSEvent) {
        guard handleDown else {
            super.mouseUp(with: event)
            return
        }
        endHandleDrag()
        endHandleLiveResize()
    }
}
#endif
