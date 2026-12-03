#if os(iOS)
import LoomPlatform

extension LoomGlassHostView {
    static func make() -> LoomGlassHostView {
        let host = LoomGlassHostView(frame: .zero)
        host.autoresizesSubviews = false
        host.accessibilityElementsHidden = true
        return host
    }

    override class var layerClass: AnyClass { LoomGlassHostLayer.self }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
}
#endif
