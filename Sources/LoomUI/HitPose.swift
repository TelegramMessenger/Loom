import LoomPlatform
import LoomCore
import LoomUICore
import LoomGeometry

extension LoomView {
    static let hitPosed = LoomHitPose.hitPosed
    static let hitEscapes = LoomHitPose.hitEscapes
    static let hitMovedChild = LoomHitPose.hitMovedChild
    static let hitPosedBelow = LoomHitPose.hitPosedBelow

    static func poseCenter(_ e: Element) -> CGPoint { LoomHitPose.poseCenter(e) }

    @inline(__always) static func isTranslation(_ t: CATransform3D) -> Bool { LoomHitPose.isTranslation(t) }

    static func unpose(_ e: Element, _ p: CGPoint) -> CGPoint? { LoomHitPose.unpose(e, p) }

    static func unposed(_ p: CGPoint, _ t: CATransform3D, about c: CGPoint) -> CGPoint? { LoomHitPose.unposed(p, t, about: c) }

    static func pose(_ e: Element) -> CGAffineTransform? { LoomHitPose.pose(e) }

    static func notePose(_ e: Element, _ posed: Bool) { LoomHitPose.notePose(e, posed) }

    static func noteEscape(_ e: Element) { LoomHitPose.noteEscape(e) }

    static func markParent(_ e: Element) { LoomHitPose.markParent(e) }

    @inline(__always) static func escapesFrame(_ e: Element) -> Bool { LoomHitPose.escapesFrame(e) }

    func drawnFrameInRoot(_ e: Element) -> CGRect { LoomHitPose.drawnFrameInRoot(e) }

    func unposedFrameInRoot(_ e: Element) -> CGRect { LoomHitPose.unposedFrameInRoot(e) }

    func drawnPoint(_ p: CGPoint, in e: Element) -> CGPoint? { LoomHitPose.drawnPoint(p, in: e) }

    func drawnContains(_ e: Element, _ p: CGPoint) -> Bool { LoomHitPose.drawnContains(e, p) }
}
