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

extension LoomGlass {
    func fill(key: LoomGlassKey, tint: CGColor, border: CGColor) {
        applyFallback(tint: tint, border: border)
        let material = LoomMaterialKey(material: UIBlurEffect.Style.systemUltraThinMaterial.rawValue, dark: key.dark)
        guard !material.reduced, let blur = LoomMaterialTemplates.clone(material) else { return }
        blur.delegate = LoomActionlessDelegate.shared
        blur.anchorPoint = .zero
        let overlay = LoomGlassLayer()
        overlay.anchorPoint = .zero
        overlay.backgroundColor = tint
        root.backgroundColor = nil
        root.addSublayer(blur)
        root.addSublayer(overlay)
        sized += [blur, overlay]
    }
}
#endif
