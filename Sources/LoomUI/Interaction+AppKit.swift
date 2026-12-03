#if os(macOS)
import LoomPlatform

extension LoomInteractionView {
    public override var isFlipped: Bool { true }

    public override func makeBackingLayer() -> CALayer {
        let layer = LoomInteractionLayer()
        layer.onOpacity = { [weak self] in self?.syncHold() }
        return layer
    }

    func prepare() {
        wantsLayer = true
    }

    public override func hitTest(_ point: CGPoint) -> NSView? { nil }

    public override func accessibilityIsIgnored() -> Bool { true }
}
#endif
