#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

extension LoomOpeningPress {
    func install() {
        monitor = LoomInputEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            self?.consume(event) == true ? nil : event
        }
        deactivation = NotificationCenter.default.addObserver(forName: LoomWindow.didResignKeyNotification, object: event.window, queue: nil) { [weak self] _ in
            self?.finish(at: nil)
        }
    }

    var isInstalled: Bool { monitor != nil }

    func uninstall() {
        if let monitor {
            LoomInputEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        if let deactivation {
            NotificationCenter.default.removeObserver(deactivation)
            self.deactivation = nil
        }
    }
}
#endif
