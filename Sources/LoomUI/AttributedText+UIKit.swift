#if os(iOS)
import LoomPlatform

extension LoomAttributedText {
    var scale: CGFloat { window?.screen.scale ?? traitCollection.displayScale }

    func setFrameSize(_ newSize: CGSize) { frame.size = newSize }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        refreshFontSmoothing()
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.displayScale != traitCollection.displayScale { refreshFontSmoothing() }
    }

    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        nil
    }
}
#endif
