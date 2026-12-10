#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

extension LoomTabGroup {
    public static var eventTime: () -> TimeInterval = { now() }
}

extension LoomTabGroupPlugin {
    func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool {
        guard gesture != nil, let local = local(point) else { return false }
        updateSelection(at: local, timestamp: LoomTabGroup.eventTime())
        return true
    }

    func pushGrabCursor() { view?.window?.cursor = .closedHand }

    func popGrabCursor() { view?.window?.cursor = .arrow }

    func startTrackingGesture() {
        guard let window = view?.window else { return }
        escapeMonitor = LoomInputEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.gesture != nil, event.window === self.view?.window, event.keyCode == 53 else { return event }
            self.cancelSelection(animated: true)
            return nil
        }
        resignObserver = NotificationCenter.default.addObserver(forName: LoomWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            self?.cancelSelection(animated: true)
        }
    }

    func stopTrackingGesture() {
        if cursorPushed {
            popGrabCursor()
            cursorPushed = false
        }
        if let escapeMonitor {
            LoomInputEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
            self.resignObserver = nil
        }
    }
}
#endif
