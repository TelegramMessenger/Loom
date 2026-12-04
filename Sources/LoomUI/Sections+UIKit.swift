#if os(iOS)
import LoomPlatform

extension LoomSectionView {
    public override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        windowWillChange(to: newWindow)
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, pagingPan == nil else { return }
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePagingPan(_:)))
        addGestureRecognizer(pan)
        pagingPan = pan
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        layoutPages()
    }

    public override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer, pan === pagingPan else {
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
        let translation = pan.translation(in: self)
        let direction = translation == .zero ? pan.velocity(in: self) : translation
        let location = pan.location(in: self)
        let start = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
        return abs(direction.x) > abs(direction.y) && canBeginPaging(towards: direction.x, at: start)
    }

    func removeScrollMonitor() {
        if let pagingPan {
            removeGestureRecognizer(pagingPan)
            self.pagingPan = nil
        }
    }

    func pagingLocation(of event: LoomInputEvent, in window: UIWindow) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    @objc func handlePagingPan(_ pan: UIPanGestureRecognizer) {
        let delta = pan.translation(in: self)
        if pan.state == .began {
            let location = pan.location(in: self)
            pagingStart = convert(CGPoint(x: location.x - delta.x, y: location.y - delta.y), to: nil)
        }
        pan.setTranslation(.zero, in: self)
        let scrollingDeltaX = LoomNavigationView.isScrollInverted ? delta.x : -delta.x
        handleScrollEvent(LoomInputEvent(type: .scrollWheel, locationInWindow: pagingStart, timestamp: ProcessInfo.processInfo.systemUptime, window: window, phase: pan.state.loomPhase, scrollingDeltaX: scrollingDeltaX, scrollingDeltaY: delta.y))
    }
}
#endif
