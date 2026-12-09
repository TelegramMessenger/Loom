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
}
#endif
