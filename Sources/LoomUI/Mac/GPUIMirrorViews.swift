#if (DEBUG || LOOM_BENCH) && os(macOS)
import AppKit

extension GPUIMirror {
    static var nativeClasses: [AnyClass] = [
        CAMetalLayer.self, NSText.self,
    ] + ["AVPlayerLayer", "AVSampleBufferDisplayLayer", "AVCaptureVideoPreviewLayer", "CAOpenGLLayer", "CALayerHost", "WKWebView", "NSTextInsertionIndicator"].compactMap { NSClassFromString($0) }
    static var materialClasses: [AnyClass] = [NSVisualEffectView.self, LoomGlassLayer.self]
        + ["NSGlassEffectView"].compactMap { NSClassFromString($0) }

    private static let glassContainer: AnyClass? = NSClassFromString("NSGlassEffectContainerView")

    static func isGlassContainer(_ delegate: CALayerDelegate) -> Bool {
        guard let glassContainer else { return false }
        return (delegate as? NSView)?.isKind(of: glassContainer) == true
    }

    static func glassContent(of layer: CALayer) -> (layer: CALayer?, tint: CGColor?)? {
        guard #available(macOS 26.0, *) else { return nil }
        if let effect = layer.delegate as? NSGlassEffectView { return (effect.contentView?.layer, effect.tintColor?.cgColor) }
        return (layer.delegate as? NSGlassEffectContainerView).map { ($0.contentView?.layer, nil) }
    }
}
#endif
