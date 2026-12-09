#if os(macOS)
import LoomPlatform

extension LoomOpeningPress {
    func install() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            self?.consume(event) == true ? nil : event
        }
        deactivation = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: nil) { [weak self] _ in
            self?.finish(at: nil)
        }
    }

    var isInstalled: Bool { monitor != nil }

    func uninstall() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        if let deactivation {
            NotificationCenter.default.removeObserver(deactivation)
            self.deactivation = nil
        }
    }
}
#endif
