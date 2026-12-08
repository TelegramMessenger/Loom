#if os(iOS)
import LoomPlatform

extension LoomScenePlugin {
    static func visibilityNotifications(of window: UIWindow) -> [(Notification.Name, AnyObject?)] {
        let scene = [UIScene.didEnterBackgroundNotification, UIScene.willEnterForegroundNotification].map { ($0, window.windowScene as AnyObject?) }
        return scene + [UIWindow.didBecomeVisibleNotification, UIWindow.didBecomeHiddenNotification].map { ($0, window as AnyObject?) }
    }

    static func windowShows(_ window: UIWindow) -> Bool {
        guard !window.isHidden else { return false }
        guard let scene = window.windowScene else { return true }
        return scene.activationState == .foregroundActive || scene.activationState == .foregroundInactive
    }
}
#endif
