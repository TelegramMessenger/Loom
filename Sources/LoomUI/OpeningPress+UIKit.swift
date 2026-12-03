#if os(iOS)
import LoomPlatform

extension LoomOpeningPress {
    var isInstalled: Bool { deactivation != nil }

    func install() {
        observeDeactivation(UIApplication.willResignActiveNotification)
    }

    func uninstall() {
        stopObservingDeactivation()
    }
}
#endif
