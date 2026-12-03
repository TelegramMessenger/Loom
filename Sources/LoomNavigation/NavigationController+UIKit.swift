#if os(iOS)
import LoomPlatform

extension LoomNavigationController {
    static func focusedView(in window: UIWindow) -> UIView? {
        firstResponder(in: window)
    }

    private static func firstResponder(in view: UIView) -> UIView? {
        if view.isFirstResponder { return view }
        for subview in view.subviews {
            if let responder = firstResponder(in: subview) { return responder }
        }
        return nil
    }
}
#endif
