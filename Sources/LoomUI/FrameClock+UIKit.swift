#if os(iOS)
import LoomPlatform

extension LoomFrameClock {
    static func visibilityNotifications(of window: UIWindow?) -> [(Notification.Name, AnyObject?)] {
        let scene = [UIScene.didEnterBackgroundNotification, UIScene.willEnterForegroundNotification, UIScene.didActivateNotification, UIScene.didDisconnectNotification].map { ($0, window?.windowScene as AnyObject?) }
        return scene + [UIWindow.didBecomeVisibleNotification, UIWindow.didBecomeHiddenNotification].map { ($0, window as AnyObject?) }
    }

    static func shows(_ window: UIWindow) -> Bool {
        let foreground = window.windowScene?.isInForeground ?? true
        return (assumeVisible || foreground) && !window.isHidden
    }

    static func screenRate(of window: UIWindow?) -> Int? {
        window?.screen.maximumFramesPerSecond
    }

    static var mainScreenRate: Int? { UIScreen.main.maximumFramesPerSecond }

    func displayLink(for view: UIView) -> CADisplayLink {
        view.window?.screen.displayLink(withTarget: self, selector: #selector(step(_:))) ?? CADisplayLink(target: self, selector: #selector(step(_:)))
    }
}

extension UIScene {
    var isInForeground: Bool {
        activationState == .foregroundActive || activationState == .foregroundInactive
    }
}
#endif
