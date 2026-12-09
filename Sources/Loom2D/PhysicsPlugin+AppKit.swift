#if os(macOS)
import LoomPlatform

extension LoomPhysicsPlugin {
    static func windowHasFocus(_ window: NSWindow) -> Bool {
        NSApp?.isActive == true && window.isKeyWindow
    }

    static let focusGainedNotifications = [NSApplication.didBecomeActiveNotification, NSWindow.didBecomeKeyNotification]

    static let focusLostNotifications = [NSApplication.didResignActiveNotification, NSWindow.didResignKeyNotification]
}
#endif
