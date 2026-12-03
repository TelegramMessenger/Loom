#if os(macOS)
import LoomPlatform

extension LoomNativeMotion {
    static func backingLayer(of view: NSView) -> CALayer? {
        view.wantsLayer = true
        return view.layer
    }

    static func animate(_ view: NSView, to frame: CGRect, duration: Double, timing: CAMediaTimingFunction) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = timing
            ctx.allowsImplicitAnimation = true
            view.animator().frame = frame
        }
    }
}
#endif
