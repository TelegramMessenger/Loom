#if os(iOS)
import LoomPlatform

extension LoomInteractionView {
    public override class var layerClass: AnyClass { LoomInteractionLayer.self }

    func prepare() {
        (layer as? LoomInteractionLayer)?.onOpacity = { [weak self] in self?.syncHold() }
        accessibilityElementsHidden = true
    }

    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
}
#endif
