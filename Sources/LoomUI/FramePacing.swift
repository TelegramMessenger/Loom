import LoomPlatform
import LoomUICore

enum LoomFramePacing {
    static let topRate: Float = 120
    static let pacedScreenRate: Float = 80

    static var mode: LoomFrameRateMode = LoomFrameRateMode(setting: ProcessInfo.processInfo.environment["LOOM_FRAME_RATE"]) ?? .auto {
        didSet { if mode != oldValue { generation &+= 1 } }
    }

    static var systemCapped = false {
        didSet { if systemCapped != oldValue { generation &+= 1 } }
    }

    private(set) static var generation = 0
    static var probe: ((LoomFrameSample) -> Void)?
    private static var observers: [NSObjectProtocol] = []

    static func observeSystem() {
        guard observers.isEmpty else { return }
        #if canImport(Darwin)
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { _ in readSystem() })
        if #available(macOS 12.0, *) {
            observers.append(center.addObserver(forName: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { _ in readSystem() })
        }
        readSystem()
        #endif
    }

    static func readSystem() {
        let info = ProcessInfo.processInfo
        #if canImport(Darwin)
        let hot = info.thermalState == .serious || info.thermalState == .critical
        #else
        let hot = false
        #endif
        systemCapped = hot || info.loomLowPowerMode
    }
}
