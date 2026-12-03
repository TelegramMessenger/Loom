#if os(iOS)
import LoomPlatform
import LoomUI

extension LoomPhysicsPlugin {
    public func mouseCancelled(_ view: LoomView, at p: CGPoint) -> Bool {
        guard pressed != nil else { return false }
        pressed = nil
        dragSamples = nil
        grabbedDeformable?.model.body.updateGrab(nil)
        grabbedDeformable = nil
        if mouseJoint >= 0 {
            world.destroyJoint(mouseJoint)
            mouseJoint = -1
            startIfNeeded()
        }
        return true
    }
}
#endif
