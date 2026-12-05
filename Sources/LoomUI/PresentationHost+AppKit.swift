#if os(macOS)
import LoomPlatform

extension LoomPresentationHost {
    public override var isFlipped: Bool { true }
    public override var wantsUpdateLayer: Bool { true }
    public override func updateLayer() {}
    public override func hitTest(_ point: CGPoint) -> NSView? { nil }
    public override func isAccessibilityElement() -> Bool { false }
}
#endif
