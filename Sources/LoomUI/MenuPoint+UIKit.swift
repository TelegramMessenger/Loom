#if os(iOS)
import LoomPlatform

extension LoomView {
    func contextEvent(at location: CGPoint) -> LoomInputEvent? {
        LoomInputEvent(type: .rightMouseDown, locationInWindow: location, timestamp: ProcessInfo.processInfo.systemUptime, window: window)
    }
}
#endif
