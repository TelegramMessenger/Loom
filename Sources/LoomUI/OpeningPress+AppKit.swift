#if os(macOS)
import LoomPlatform

extension LoomOpeningPress {
    var isInstalled: Bool { monitor != nil }

    func install() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            self?.consume(event) == true ? nil : event
        }
        observeDeactivation(NSApplication.didResignActiveNotification)
    }

    func uninstall() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        stopObservingDeactivation()
    }
}
#endif
