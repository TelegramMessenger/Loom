#if os(macOS)
import LoomPlatform

extension LoomLayerBackedProgressView {
    public override func hitTest(_ point: CGPoint) -> NSView? { nil }

    public override func layout() {
        super.layout()
        redraw()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        redraw()
    }
}
#endif
