#if os(macOS)
import LoomPlatform

extension LoomNavigationView {
    final class PageLayerView: NSView {
        override var isFlipped: Bool { true }
    }

    public override var isFlipped: Bool { true }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        windowWillChange(to: newWindow)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.handleSwipeEvent(event)
            return event
        }
    }

    public override func resizeSubviews(withOldSize oldSize: CGSize) {
        layoutPages()
    }

    func removeSwipeMonitor() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    private func fingerDelta(_ event: NSEvent) -> CGFloat {
        LoomNavigationView.isScrollInverted ? event.scrollingDeltaX : -event.scrollingDeltaX
    }

    private func pointerInside(_ window: NSWindow) -> CGPoint? {
        let p = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return bounds.contains(p) ? p : nil
    }

    public func handleSwipeEvent(_ event: NSEvent) {
        guard event.type == .scrollWheel, let window, event.window == nil || event.window === window else { return }
        let phase = event.phase
        if phase.contains(.began) {
            guard swipe == nil, event.scrollingDeltaY == 0, event.scrollingDeltaX != 0, fingerDelta(event) > 0, let p = pointerInside(window) else { return }
            if let shouldBeginSwipe, !shouldBeginSwipe(p) { return }
            beginInteractivePop()
        } else if phase.contains(.changed) {
            guard var current = swipe, pointerInside(window) != nil else { return }
            if current.started {
                current.delta += fingerDelta(event)
            } else {
                current.started = true
                current.delta = 0
            }
            swipe = current
            updateInteractivePop(delta: current.delta)
        } else if phase.contains(.ended) || phase.contains(.cancelled) {
            guard swipe != nil else { return }
            endInteractivePop()
        }
    }
}

extension LoomNavigationView.Page {
    override var isFlipped: Bool { true }

    override func resizeSubviews(withOldSize oldSize: CGSize) {
        layoutContent()
    }

    override func setFrameOrigin(_ newOrigin: CGPoint) {
        let changed = newOrigin.y != frame.minY
        super.setFrameOrigin(newOrigin)
        if changed { layoutBackdrop() }
    }
}
#endif
