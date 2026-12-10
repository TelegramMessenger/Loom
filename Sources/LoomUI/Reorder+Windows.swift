#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

extension LoomReorder {
    var liftsOnHold: Bool { hold }
}

extension LoomView {
    func slideLiftedNatives(_ lift: LoomLiftView, from: CGPoint, to dest: CGRect, duration: Double) {
        for v in lift.subviews {
            v.animateFrame(to: v.frame.offsetBy(dx: dest.minX - from.x, dy: dest.minY - from.y), duration: duration)
        }
    }
}
#endif
