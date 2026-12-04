#if os(macOS)
import LoomPlatform

enum LoomDisplayOptions {
    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var reduceTransparency: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
    static var notificationCenter: NotificationCenter { NSWorkspace.shared.notificationCenter }
    static let changeNotifications = [NSWorkspace.accessibilityDisplayOptionsDidChangeNotification]
}
#endif
