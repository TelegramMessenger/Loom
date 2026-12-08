#if os(macOS)
import LoomPlatform

extension LoomScenePlugin {
    static func visibilityNotifications(of window: NSWindow) -> [(Notification.Name, AnyObject?)] {
        [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification].map { ($0, window) }
    }

    static func windowShows(_ window: NSWindow) -> Bool {
        window.occlusionState.contains(.visible) && !window.isMiniaturized
    }
}
#endif
