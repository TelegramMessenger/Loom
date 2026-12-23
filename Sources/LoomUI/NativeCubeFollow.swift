import Foundation
import LoomCore
import LoomGeometry

struct LoomNativeCubeFace {
    let state: LoomCubeState
    let index: Int
    let box: CGRect
    let settleFrom: CGFloat?
    let place: (LoomTransform3D) -> LoomTransform3D

    var opacity: Float { state.faceOpacity(index, at: state.progress) }
    var turnsByHand: Bool { settleFrom == nil && !state.settle }

    func pose(at progress: CGFloat) -> LoomTransform3D {
        place(LoomTransform3D(state.transform(face: index, at: progress, in: box)))
    }

    func settleSteps(from: CGFloat) -> [LoomTransform3D] {
        let steps = LoomView.cubeFollowSamples
        return (0..<steps).map { step in
            let time = (Double(step) + 0.5) / Double(steps)
            return pose(at: from + (state.progress - from) * CGFloat(LoomResidualCurve.bezier(time, 0.42, 0, 0.58, 1)))
        }
    }
}

extension LoomView {
    static let cubeFollowKey = "loom.cube"
    static let cubeFadeFollowKey = "loom.cubeFade"
    static let cubeFollowSamples = 60
    static let cubeSettleSeconds = 0.25

    static func cubeFace(of e: Element) -> (container: Element, index: Int, state: LoomCubeState)? {
        guard let (parent, index) = Renderer.cubeFace(of: e), let state = LoomCubeState(parent.style.cube) else { return nil }
        return (parent, index, state)
    }

    func followCube(_ control: LoomNativeControl, _ e: Element, id: ObjectIdentifier) {
        guard let face = LoomView.cubeFace(of: e) else {
            cubeFollowers.remove(id)
            endCubeFollow(control.view)
            return
        }
        cubeFollowers.insert(id)
        let frame = unposedFrameInRoot(face.container)
        LoomNativeCubeFace(
            state: face.state, index: face.index,
            box: face.state.box.map { $0.offsetBy(dx: frame.minX, dy: frame.minY) } ?? frame,
            settleFrom: (face.container.renderObject as? LoomLayer).flatMap { renderer.cubeSettles[ObjectIdentifier($0)] },
            place: { self.nativeLayerTransform($0, for: control) }
        ).show(on: control.view)
    }
}
