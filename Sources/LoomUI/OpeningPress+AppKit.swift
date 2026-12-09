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
}
#endif
