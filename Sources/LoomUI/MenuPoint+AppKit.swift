#if os(macOS)
import LoomPlatform

extension LoomView {
    func automationMenuEvent(at location: CGPoint) -> NSEvent? {
        NSEvent.mouseEvent(with: .rightMouseDown, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    }
}
#endif
