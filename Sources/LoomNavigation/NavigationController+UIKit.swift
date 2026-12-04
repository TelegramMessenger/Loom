#if os(iOS)
import LoomPlatform

extension LoomNavigationController {
    static func focusedView(in window: UIWindow) -> UIView? {
        window.firstResponder as? UIView
    }
}

extension LoomNavigationStage {
    static func pageSizeAnimation(from bounds: CGRect, to target: CGRect) -> (keyPath: String, from: NSValue, to: NSValue) {
        ("bounds.size", NSValue(size: bounds.size), NSValue(size: target.size))
    }
}
#endif
