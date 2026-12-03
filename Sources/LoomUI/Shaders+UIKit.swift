#if os(iOS)
import LoomPlatform
import Metal

extension LoomShaders {
    static func storageMode(_ device: MTLDevice) -> MTLStorageMode { .shared }
}

extension LoomShaderState {
    var displaySpace: CGColorSpace {
        guard window?.traitCollection.displayGamut == .P3, let p3 = CGColorSpace(name: CGColorSpace.displayP3) else { return LoomRasterSpace.sRGB }
        return p3
    }
}

extension LoomShaderTicker {
    static let visibilityNotifications = [UIScene.didActivateNotification, UIWindow.didBecomeVisibleNotification]
    static var displayOptionsCenter: NotificationCenter { .default }
    static let displayOptionsDidChangeNotification = UIAccessibility.reduceMotionStatusDidChangeNotification

    static func isOnScreen(_ window: UIWindow) -> Bool {
        guard !window.isHidden, let state = window.windowScene?.activationState else { return false }
        return state == .foregroundActive || state == .foregroundInactive
    }

    func start() {
        let l = CADisplayLink(target: self, selector: #selector(step))
        l.add(to: .main, forMode: .common)
        link = l
    }
}
#endif
