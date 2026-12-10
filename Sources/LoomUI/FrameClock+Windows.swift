#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

extension LoomFrameClock {
    static func visibilityNotifications(of window: LoomWindow) -> [(Notification.Name, AnyObject?)] {
        [(LoomWindow.didChangeOcclusionStateNotification, window)]
    }

    static func shows(_ window: LoomWindow) -> Bool {
        (assumeVisible || window.isVisible) && !window.isMiniaturized
    }

    static func screenRate(of window: LoomWindow?) -> Int? { window?.maximumFramesPerSecond }

    static var mainScreenRate: Int? { nil }
}
#endif
