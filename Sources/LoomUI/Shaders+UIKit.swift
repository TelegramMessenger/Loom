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
    static let visibilityNotifications = LoomFrameClock.visibilityNotifications(of: nil).map { $0.0 }

    static func isOnScreen(_ window: UIWindow) -> Bool {
        LoomFrameClock.shows(window)
    }

    func start() {
        let l = CADisplayLink(target: self, selector: #selector(step))
        l.add(to: .main, forMode: .common)
        link = l
    }
}
#endif
