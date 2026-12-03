#if os(iOS)
import LoomPlatform

extension LoomNavigationView {
    typealias PageLayerView = UIView

    private static let swipeCommitVelocity: CGFloat = 600

    public override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        windowWillChange(to: newWindow)
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, monitor == nil else { return }
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleSwipePan(_:)))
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
        guard interactivePop, pages.count > 1, velocity.x > abs(velocity.y) else { return false }
        return shouldBeginSwipe?(pan.location(in: self)) ?? true
    }

    func removeSwipeMonitor() {
        if let pan = monitor as? UIGestureRecognizer {
            removeGestureRecognizer(pan)
        }
        monitor = nil
    }

    @objc private func handleSwipePan(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            beginInteractivePop()
        case .changed:
            updateInteractivePop(delta: pan.translation(in: self).x)
        case .ended:
            endInteractivePop(commit: pan.velocity(in: self).x > Self.swipeCommitVelocity ? true : nil)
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
