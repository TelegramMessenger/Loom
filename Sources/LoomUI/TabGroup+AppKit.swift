#if os(macOS)
import LoomPlatform

extension LoomTabGroup {
    public static var eventTime: () -> TimeInterval = { NSApp.currentEvent?.timestamp ?? now() }
    static var displayOptionsCenter: NotificationCenter { NSWorkspace.shared.notificationCenter }
    static let displayOptionsNotifications = [NSWorkspace.accessibilityDisplayOptionsDidChangeNotification]
}

extension LoomTabGroupPlugin {
    func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool {
        guard dragSelection(to: point) else { return false }
        if !cursorPushed, let gesture, gesture.reordersTabs, gesture.isDragging {
            NSCursor.closedHand.push()
            cursorPushed = true
        }
        return true
    }

    func startTrackingGesture() {
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.gesture != nil, event.window === self.view?.window, event.keyCode == 53 else { return event }
            self.cancelSelection(animated: true)
            return nil
        }
        if let window = view?.window {
            resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
                self?.cancelSelection(animated: true)
            }
        }
    }

    func stopTrackingGesture() {
        if cursorPushed {
            NSCursor.pop()
            cursorPushed = false
        }
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
            self.resignObserver = nil
        }
    }
}
#endif
