#if os(iOS)
import LoomPlatform

extension LoomFrameClock {
    static func visibilityNotifications(of window: UIWindow) -> [(Notification.Name, AnyObject?)] {
        [UIScene.didEnterBackgroundNotification, UIScene.willEnterForegroundNotification, UIScene.didDisconnectNotification].map { ($0, window.windowScene) }
    }

    static func shows(_ window: UIWindow) -> Bool {
        let foreground = window.windowScene.map { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive } ?? true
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
#endif
