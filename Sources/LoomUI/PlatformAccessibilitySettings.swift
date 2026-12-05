#if canImport(AppKit)
import AppKit

public enum PlatformAccessibilitySettings {
    public static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    public static var reduceTransparency: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
    public static var isScreenReaderRunning: Bool { NSWorkspace.shared.isVoiceOverEnabled }
    public static var notificationCenter: NotificationCenter { NSWorkspace.shared.notificationCenter }
    public static let displayOptionsDidChangeNotification = NSWorkspace.accessibilityDisplayOptionsDidChangeNotification
}
#endif
