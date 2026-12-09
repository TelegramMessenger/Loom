#if os(macOS)
import LoomPlatform

extension LoomScrollRaisedView {
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
    override func isAccessibilityElement() -> Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let owner, let scroll, !isHidden else { return nil }
        let p = convert(point, from: superview)
        return owner.renderer.scrollRaisedHit(p, scroll: scroll) ? owner : nil
    }
}

extension LoomRaisedView {
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
    override func isAccessibilityElement() -> Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let owner = owner, !isHidden else { return nil }
        if let v = super.hitTest(point), v !== self { return v }
        let p = convert(point, from: superview)
        return owner.renderer.raisedHit(p, in: content) ? owner : nil
    }
}
#endif
