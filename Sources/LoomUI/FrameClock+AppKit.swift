#if os(macOS)
import LoomPlatform

extension LoomFrameClock {
    static func visibilityNotifications(of window: NSWindow) -> [(Notification.Name, AnyObject?)] {
        [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification, NSWindow.didChangeScreenNotification].map { ($0, window) }
    }

    static func shows(_ window: NSWindow) -> Bool {
        (assumeVisible || window.occlusionState.contains(.visible)) && !window.isMiniaturized
    }

    static func screenRate(of window: NSWindow?) -> Int? {
        window?.screen?.loomMaximumFramesPerSecond
    }

    static var mainScreenRate: Int? { NSScreen.main?.loomMaximumFramesPerSecond }

    @available(macOS 14.0, *)
    func displayLink(for view: NSView) -> CADisplayLink {
        view.displayLink(target: self, selector: #selector(step(_:)))
    }
}

extension LoomView {
    func configurePagerFrameRate() {}
}

extension LoomLayerScrollMotion {
    static var holdsGestureRate = ProcessInfo.processInfo.environment["LOOM_GESTURE_RATE"] != "0"

    func syncTouchReleaseFrameRate() {}
}
#endif
