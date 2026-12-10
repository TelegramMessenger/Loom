#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

extension LoomSystemHapticPerformer {
    func performSystemHaptic(_ kind: LoomHapticKind, timing: LoomHapticTiming) {}
}

extension LoomHaptics {
    static func appIsActive(for view: LoomView) -> Bool {
        view.window?.isKeyWindow == true
    }
}
#endif
