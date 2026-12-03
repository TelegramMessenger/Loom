#if os(iOS)
import LoomPlatform

extension LoomMagnifyView {
    var scale: CGFloat { window?.screen.scale ?? UIScreen.main.scale }

    func setContentFrame(_ frame: CGRect, animated: Bool) {
        if animated {
            UIView.animate(withDuration: 0.25) { self.contentView.frame = frame }
        } else {
            contentView.frame = frame
        }
    }

    public override var frame: CGRect {
        get { super.frame }
        set {
            let oldSize = bounds.size
            super.frame = newValue
            if bounds.size != oldSize { updateLayout(size: frame.size, animated: false) }
        }
    }

    public override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        windowWillChange(to: newWindow)
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, gestureRecognizers?.isEmpty ?? true else { return }
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:))))
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:))))
        addGestureRecognizer(doubleTap)
    }

    public override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer is UIPanGestureRecognizer, gestureRecognizer.view === self else {
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
        let size = magnifiedSize
        return size.width > frame.width || size.height > frame.height
    }

    @objc private func handlePinch(_ pinch: UIPinchGestureRecognizer) {
        let phase: LoomInputEvent.Phase
        switch pinch.state {
        case .began: phase = .began
        case .changed: phase = .changed
        default: phase = .ended
        }
        magnify(by: pinch.scale - 1, at: pinch.location(in: self), phase: phase)
        pinch.scale = 1
    }

    @objc private func handleDoubleTap(_ tap: UITapGestureRecognizer) {
        smartMagnify(at: tap.location(in: self))
    }

    @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
        let location = pan.location(in: self)
        switch pan.state {
        case .began: beginDrag(at: location)
        case .changed: drag(to: location)
        default: endDrag()
        }
    }
}
#endif
