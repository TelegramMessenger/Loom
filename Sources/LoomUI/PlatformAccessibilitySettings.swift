#if canImport(AppKit)
import AppKit

public enum PlatformAccessibilitySettings {
    public static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    public static var reduceTransparency: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
    public static var isScreenReaderRunning: Bool { NSWorkspace.shared.isVoiceOverEnabled }
    public static var notificationCenter: NotificationCenter { NSWorkspace.shared.notificationCenter }
    public static let displayOptionsDidChangeNotification = NSWorkspace.accessibilityDisplayOptionsDidChangeNotification
}
#elseif os(Windows)
import Foundation
import LoomPlatform

public enum PlatformAccessibilitySettings {
    public static var reduceMotion = false { didSet { if reduceMotion != oldValue { changed() } } }
    public static var reduceTransparency = false { didSet { if reduceTransparency != oldValue { changed() } } }
    public static var isScreenReaderRunning: Bool { LoomScreenReader.isRunning() }
    public static let notificationCenter = NotificationCenter.default
    public static let displayOptionsDidChangeNotification = Notification.Name("LoomAccessibilityDisplayOptionsDidChange")

    private static func changed() {
        notificationCenter.post(name: displayOptionsDidChangeNotification, object: nil)
    }
}
#endif
