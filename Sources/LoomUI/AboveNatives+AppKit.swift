#if os(macOS)
import LoomPlatform

extension LoomScrollRaisedView {
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
    override func isAccessibilityElement() -> Bool { false }

    override func hitTest(_ point: CGPoint) -> NSView? {
        ownerHit(at: convert(point, from: superview))
    }
}

extension LoomRaisedView {
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
    override func isAccessibilityElement() -> Bool { false }

    override func hitTest(_ point: CGPoint) -> NSView? {
        ownerHit(at: convert(point, from: superview)) { super.hitTest(point) }
    }
}
#endif
