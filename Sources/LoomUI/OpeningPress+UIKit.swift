#if os(iOS)
import LoomPlatform

extension LoomOpeningPress {
    static func cancel(from source: LoomView) {
        guard let press = tracking, press.source === source else { return }
        press.finish(at: nil)
    }

    var isInstalled: Bool { deactivation != nil }

    func install() {
        observeDeactivation(UIApplication.willResignActiveNotification)
    }

    func uninstall() {
        stopObservingDeactivation()
    }
}
#endif
