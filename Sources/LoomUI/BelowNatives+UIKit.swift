#if os(iOS)
import LoomPlatform

extension LoomBelowView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
}
#endif
