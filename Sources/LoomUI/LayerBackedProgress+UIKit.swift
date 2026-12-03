#if os(iOS)
import LoomPlatform

extension LoomLayerBackedProgressView {
    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }

    public override func layoutSubviews() {
        super.layoutSubviews()
        redraw()
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.displayScale != traitCollection.displayScale { redraw() }
    }
}
#endif
