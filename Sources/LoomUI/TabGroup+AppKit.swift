#if os(macOS)
import LoomPlatform

extension LoomTabGroup {
    public static var eventTime: () -> TimeInterval = { NSApp.currentEvent?.timestamp ?? now() }
}

extension LoomTabGroupPlugin {
    func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool {
        guard gesture != nil, let local = local(point) else { return false }
        updateSelection(at: local, timestamp: LoomTabGroup.eventTime())
        return true
    }

    func pushGrabCursor() { NSCursor.closedHand.push() }

    func popGrabCursor() { NSCursor.pop() }

    func startTrackingGesture() {
        if let window = view?.window {
            escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.gesture != nil, event.window === self.view?.window, event.keyCode == 53 else { return event }
                self.cancelSelection(animated: true)
                return nil
            }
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
