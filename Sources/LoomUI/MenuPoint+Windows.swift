#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

extension LoomView {
    func contextEvent(at location: CGPoint) -> LoomInputEvent? {
        LoomInputEvent(type: .rightMouseDown, locationInWindow: location, timestamp: ProcessInfo.processInfo.systemUptime, window: window)
    }
}
#endif
