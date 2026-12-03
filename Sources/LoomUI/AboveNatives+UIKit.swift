#if os(iOS)
import LoomPlatform

extension LoomScrollRaisedView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        ownerHit(at: point)
    }
}

extension LoomRaisedView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        ownerHit(at: point) { super.hitTest(point, with: event) }
    }
}
#endif
