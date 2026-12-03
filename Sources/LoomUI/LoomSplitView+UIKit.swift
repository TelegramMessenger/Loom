#if os(iOS)
import LoomPlatform

extension LoomSplitSidebarSide {
    public func isRight(in direction: UIUserInterfaceLayoutDirection) -> Bool {
        (self == .trailing) != (direction == .rightToLeft)
    }
}

public protocol LoomSplitViewDelegate: AnyObject {
    func splitViewDidNeedSwapToLayout(state: LoomSplitState)
    func splitViewIsCanMinimisize() -> Bool
    func splitViewShouldResize(at point: CGPoint)
    func splitViewDidEndResize()
}

public extension LoomSplitViewDelegate {
    func splitViewIsCanMinimisize() -> Bool { false }
    func splitViewShouldResize(at point: CGPoint) {}
    func splitViewDidEndResize() {}
}

extension LoomSplitBackdrop {
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        pressed = true
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        release(at: touch.location(in: self))
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        pressed = false
    }
}

extension LoomSplitView: UIPointerInteractionDelegate {
    typealias HandleTracking = UIPointerInteraction

    private static let handlePointerLength: CGFloat = 24

    static var systemReducesMotion: Bool {
        UIAccessibility.isReduceMotionEnabled
    }

    public override var frame: CGRect {
        get { super.frame }
        set { super.frame = CGRect(origin: newValue.origin, size: CGSize(width: Swift.max(0, newValue.size.width), height: Swift.max(0, newValue.size.height))) }
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if isAnimating {
            LoomSplitTicker.shared.refresh()
        }
        refreshHandleTracking()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        layoutPanes()
    }

    func isShowing(in window: UIWindow) -> Bool {
        !window.isHidden && window.windowScene?.activationState != .background
    }

    func setSubviewOrder(_ ordered: [UIView]) {
        for (index, view) in ordered.enumerated() {
            insertSubview(view, at: index)
        }
    }

    public override var accessibilityElements: [Any]? {
        get { accessibilityOrder }
        set { super.accessibilityElements = newValue }
    }

    func refreshHandleTracking() {
        let rect = handleActive && window != nil ? handleFrame : .zero
        guard rect.width > 0, rect.height > 0 else {
            if let handleTracking {
                removeInteraction(handleTracking)
                self.handleTracking = nil
            }
            return
        }
        if let handleTracking {
            handleTracking.invalidate()
        } else {
            let interaction = UIPointerInteraction(delegate: self)
            addInteraction(interaction)
            handleTracking = interaction
        }
    }

    public func pointerInteraction(_ interaction: UIPointerInteraction, regionFor request: UIPointerRegionRequest, defaultRegion: UIPointerRegion) -> UIPointerRegion? {
        guard delegate?.splitViewIsCanMinimisize() == true, inHandle(request.location) else { return nil }
        return UIPointerRegion(rect: handleFrame)
    }

    public func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        UIPointerStyle(shape: .verticalBeam(length: Self.handlePointerLength))
    }

    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if handleActive, !isHidden, inHandle(point) {
            return self
        }
        return super.hitTest(point, with: event)
    }

    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, inHandle(touch.location(in: self)) else {
            super.touchesBegan(touches, with: event)
            return
        }
        handleDown = true
    }

    public override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard handleDown, let touch = touches.first else {
            super.touchesMoved(touches, with: event)
            return
        }
        let current = touch.location(in: self)
        guard delegate?.splitViewIsCanMinimisize() == true, passesDragThreshold(current) else { return }
        resizeSidebar(to: current)
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard handleDown else {
            super.touchesEnded(touches, with: event)
            return
        }
        endHandleDrag()
    }

    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard handleDown else {
            super.touchesCancelled(touches, with: event)
            return
        }
        endHandleDrag()
    }
}
#endif
