#if os(iOS)
import LoomPlatform

extension LoomView {
    func automationMenuEvent(at location: CGPoint) -> LoomInputEvent? {
        LoomInputEvent(type: .rightMouseDown, locationInWindow: location, timestamp: ProcessInfo.processInfo.systemUptime, window: window)
    }
}
#endif
