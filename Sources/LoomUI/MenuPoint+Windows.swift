#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

extension LoomView {
    func contextEvent(at location: CGPoint) -> LoomInputEvent? {
        LoomInputEvent(type: .rightMouseDown, locationInWindow: location, timestamp: ProcessInfo.processInfo.systemUptime, window: window)
    }

    func openKeyboardMenu(for event: LoomInputEvent) -> Bool {
        guard event.keyCode == 0x6E || event.keyCode == 0x6D && event.modifierFlags.contains(.shift) else { return false }
        guard !event.isARepeat, let point = keyboardMenuPoint, let press = contextEvent(at: convert(point, to: nil)) else { return true }
        openContextMenu(press, at: point)
        return true
    }

    private var keyboardMenuPoint: CGPoint? {
        if let e = focused ?? (textSelection.hasSelection ? textSelection.element : nil) {
            let rect = rect(of: e).intersection(bounds)
            return rect.isEmpty ? nil : CGPoint(x: rect.midX, y: rect.midY)
        }
        guard let point = window.map({ convert($0.mouseLocationOutsideOfEventStream, from: nil) }), bounds.contains(point) else { return nil }
        return point
    }
}
#endif
