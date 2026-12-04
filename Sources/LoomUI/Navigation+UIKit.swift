#if os(iOS)
import LoomPlatform

extension LoomNavigationView {
    typealias PageLayerView = UIView

    private static let swipeCommitVelocity: CGFloat = 600
    private static let swipeEdgeWidth: CGFloat = 24

    public override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        windowWillChange(to: newWindow)
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, swipePan == nil else { return }
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleSwipePan(_:)))
        addGestureRecognizer(pan)
        swipePan = pan
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        layoutPages()
    }

    public override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer, pan === swipePan else {
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
        let velocity = pan.velocity(in: self)
        let location = pan.location(in: self)
        let translation = pan.translation(in: self)
        let start = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
        guard interactivePop, pages.count > 1, velocity.x > abs(velocity.y), start.x <= Self.swipeEdgeWidth else { return false }
        return shouldBeginSwipe?(start) ?? true
    }

    func removeSwipeMonitor() {
        if let swipePan {
            removeGestureRecognizer(swipePan)
            self.swipePan = nil
        }
    }

    @objc func handleSwipePan(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            beginInteractivePop()
        case .changed:
            updateInteractivePop(delta: pan.translation(in: self).x)
        case .ended:
            let velocity = pan.velocity(in: self).x
            endInteractivePop(commit: abs(velocity) > Self.swipeCommitVelocity ? velocity > 0 : nil)
        default:
            endInteractivePop(commit: false)
        }
    }
}

extension LoomNavigationView.Page {
    override func layoutSubviews() {
        super.layoutSubviews()
        layoutContent()
    }

    override var frame: CGRect {
        get { super.frame }
        set {
            let changed = newValue.minY != super.frame.minY
            super.frame = newValue
            if changed { layoutBackdrop() }
        }
    }
}
#endif
