#if os(iOS)
import LoomPlatform

extension LoomFireTimerView {
    var scale: CGFloat { max(1, window?.screen.scale ?? traitCollection.displayScale) }

    public override var isHidden: Bool {
        get { super.isHidden }
        set {
            super.isHidden = newValue
            refreshVisibility()
        }
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        layoutTimer()
        refreshVisibilityIfChanged()
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        moveTimerToWindow()
    }

    public override func didMoveToSuperview() {
        super.didMoveToSuperview()
        refreshVisibilityIfChanged()
    }

    private func refreshVisibilityIfChanged() {
        if timer.visible != isShown { refreshVisibility() }
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.displayScale != traitCollection.displayScale { rescaleTimer() }
    }
}
#endif
