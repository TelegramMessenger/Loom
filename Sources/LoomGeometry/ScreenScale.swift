import Foundation

public struct System {
    private static let lock = NSLock()
    private static var storedScale: CGFloat = 2.0

    public static func updateScaleFactor(_ value: CGFloat) {
        lock.lock()
        storedScale = value
        lock.unlock()
    }

    public static var backingScale: CGFloat {
        lock.lock()
        defer { lock.unlock() }
        return storedScale
    }

    public static var pixel: CGFloat { 1 / backingScale }

    public static var isScrollInverted: Bool {
        UserDefaults.standard.object(forKey: "com.apple.swipescrolldirection") as? Bool ?? true
    }

    public static var supportsTransparentFontDrawing: Bool {
        if #available(macOS 10.15, *) { return true }
        return backingScale > 1
    }
}
