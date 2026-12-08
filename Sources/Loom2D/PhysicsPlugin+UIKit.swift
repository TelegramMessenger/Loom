#if os(iOS)
import LoomPlatform
import LoomUI

extension LoomPhysicsPlugin {
    static func windowHasFocus(_ window: UIWindow) -> Bool {
        guard window.isKeyWindow else { return false }
        guard let scene = window.windowScene else { return true }
        return scene.activationState == .foregroundActive
    }

    static let focusGainedNotifications = [UIScene.didActivateNotification, UIWindow.didBecomeKeyNotification]
    static let focusLostNotifications = [UIScene.willDeactivateNotification, UIWindow.didResignKeyNotification]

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
