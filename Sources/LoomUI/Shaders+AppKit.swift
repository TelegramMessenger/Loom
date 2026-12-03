#if os(macOS)
import LoomPlatform
import Metal

extension LoomShaders {
    static func storageMode(_ device: MTLDevice) -> MTLStorageMode {
        device.loomUnifiedMemory ? .shared : .managed
    }
}

extension LoomShaderState {
    var displaySpace: CGColorSpace {
        let w = window
        return w?.colorSpace?.cgColorSpace ?? (w?.screen ?? NSScreen.main)?.colorSpace?.cgColorSpace ?? LoomRasterSpace.sRGB
    }
}

extension LoomShaderTicker {
    static let visibilityNotifications = [NSWindow.didChangeOcclusionStateNotification]
    static var displayOptionsCenter: NotificationCenter { NSWorkspace.shared.notificationCenter }
    static let displayOptionsDidChangeNotification = NSWorkspace.accessibilityDisplayOptionsDidChangeNotification

    static func isOnScreen(_ window: NSWindow) -> Bool {
        window.isVisible && window.occlusionState.contains(.visible)
    }

    func start() {
        if #available(macOS 14.0, *), let screen = NSScreen.main {
            let l = screen.displayLink(target: self, selector: #selector(step))
            l.add(to: .main, forMode: .common)
            link = l
        } else {
            let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.step() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }
}
#endif
