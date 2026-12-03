#if os(iOS)
import LoomPlatform

extension LoomNavigationController {
    static func focusedView(in window: UIWindow) -> UIView? {
        window.firstResponder as? UIView
    }
}
#endif
