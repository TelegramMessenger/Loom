#if os(iOS)
import LoomPlatform

enum LoomDisplayOptions {
    static var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }
    static var reduceTransparency: Bool { UIAccessibility.isReduceTransparencyEnabled }
    static var notificationCenter: NotificationCenter { .default }
    static let changeNotifications = [UIAccessibility.reduceMotionStatusDidChangeNotification, UIAccessibility.reduceTransparencyStatusDidChangeNotification]
}
#endif
