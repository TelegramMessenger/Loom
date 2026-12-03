#if os(iOS)
import LoomPlatform

extension LoomTabGroup {
    public static var eventTime: () -> TimeInterval = { now() }
    static var displayOptionsCenter: NotificationCenter { .default }
    static let displayOptionsNotifications = [UIAccessibility.reduceMotionStatusDidChangeNotification, UIAccessibility.reduceTransparencyStatusDidChangeNotification]
}

extension LoomTabGroupPlugin {
    func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool {
        dragSelection(to: point)
    }

    func startTrackingGesture() {
        if let scene = view?.window?.windowScene {
            resignObserver = NotificationCenter.default.addObserver(forName: UIScene.willDeactivateNotification, object: scene, queue: .main) { [weak self] _ in
                self?.cancelSelection(animated: true)
            }
        }
    }

    func stopTrackingGesture() {
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
            self.resignObserver = nil
        }
    }

    func mouseCancelled(_ view: LoomView, at point: CGPoint) -> Bool {
        guard gesture != nil else { return false }
        cancelSelection()
        return true
    }

    func keyDown(_ view: LoomView, event: LoomInputEvent) -> Bool {
        guard gesture != nil, event.keyCode == 53 else { return false }
        cancelSelection(animated: true)
        return true
    }
}
#endif
