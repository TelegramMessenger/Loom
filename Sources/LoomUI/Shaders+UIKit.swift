#if os(iOS)
import LoomPlatform
import Metal

extension LoomShaders {
    static func storageMode(_ device: MTLDevice) -> MTLStorageMode { .shared }
}

extension LoomShaderState {
    var displaySpace: CGColorSpace { LoomRasterSpace.of(window) }
}

extension LoomShaderTicker {
    static let visibilityNotifications = [UIScene.didActivateNotification, UIWindow.didBecomeVisibleNotification]

    static func isOnScreen(_ window: UIWindow) -> Bool {
        !window.isHidden && window.windowScene?.isInForeground == true
    }

    func start() {
        let l = CADisplayLink(target: self, selector: #selector(step))
        l.add(to: .main, forMode: .common)
        link = l
    }
}
#endif
