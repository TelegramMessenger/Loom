#if os(iOS)
import LoomPlatform

extension LoomPresentationHost {
    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
}
#endif
