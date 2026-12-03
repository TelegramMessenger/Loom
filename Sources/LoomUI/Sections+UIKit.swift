#if os(iOS)
import LoomPlatform

extension LoomSectionView {
    public override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        windowWillChange(to: newWindow)
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, monitor == nil else { return }
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePagingPan(_:)))
        addGestureRecognizer(pan)
        monitor = pan
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        layoutPages()
    }

    public override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer, pan === monitor as AnyObject? else {
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
        let velocity = pan.velocity(in: self)
        let delta = LoomNavigationView.isScrollInverted ? velocity.x : -velocity.x
        return abs(velocity.x) > abs(velocity.y) && canBeginPaging(towards: delta, at: pan.location(in: self))
    }

    func removeScrollMonitor() {
        if let pan = monitor as? UIGestureRecognizer {
            removeGestureRecognizer(pan)
        }
        monitor = nil
    }

    func pagingLocation(of event: LoomInputEvent, in window: UIWindow) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    @objc private func handlePagingPan(_ pan: UIPanGestureRecognizer) {
        let delta = pan.translation(in: self)
        pan.setTranslation(.zero, in: self)
        handleScrollEvent(LoomInputEvent(type: .scrollWheel, locationInWindow: pan.location(in: nil), timestamp: ProcessInfo.processInfo.systemUptime, window: window, phase: Self.scrollPhase(of: pan.state), scrollingDeltaX: delta.x, scrollingDeltaY: delta.y))
    }

    private static func scrollPhase(of state: UIGestureRecognizer.State) -> LoomInputEvent.Phase {
        switch state {
        case .began: return .began
        case .changed: return .changed
        case .ended: return .ended
        default: return .cancelled
        }
    }
}
#endif
