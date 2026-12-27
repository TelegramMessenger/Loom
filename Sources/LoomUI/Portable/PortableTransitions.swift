#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomCoreAnimation
import LoomNavigation

public typealias LoomStageCurve = LoomNavigation.LoomStageCurve

public extension LoomHost {
    func shake(beep: Bool = true) {
        if beep { LoomModalMorph.beep() }
        guard let layer = hostView?.layer else { return }
        layer.applyKeyframes(LoomShakeMotion.keyframes, LoomKeyframeMirrorOptions(maximumDuration: 1, maximumRepeats: Float(LoomShakeMotion.repeats)), completion: nil)
    }
}
#endif
