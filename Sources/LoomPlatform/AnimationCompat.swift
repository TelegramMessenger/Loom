#if os(macOS)
import AppKit

extension NSView {
    package func animateFrame(to frame: CGRect, duration: Double) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ctx.allowsImplicitAnimation = true
            animator().frame = frame
        }
    }
}
#else
import UIKit

extension UIView {
    package func animateFrame(to frame: CGRect, duration: Double) {
        UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
            self.frame = frame
        }
    }
}
#endif
