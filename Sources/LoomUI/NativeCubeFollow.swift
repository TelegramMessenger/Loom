import AppKit
import LoomCore
import LoomCoreAnimationCA
import LoomGeometry

extension LoomView {
    static let cubeFollowKey = "loom.cube"
    static let cubeFadeFollowKey = "loom.cubeFade"
    static let cubeFollowSamples = 60

    static func cubeFace(of e: Element) -> (container: Element, index: Int, state: LoomCubeState)? {
        guard let (parent, index) = LoomCubeGeometry.face(of: e), let state = LoomCubeState(parent.style.cube) else { return nil }
        return (parent, index, state)
    }

    func followCube(_ control: LoomNativeControl, _ e: Element, id: ObjectIdentifier) {
        let view = control.view
        guard let face = LoomView.cubeFace(of: e) else {
            cubeFollowers.remove(id)
            endCubeFollow(view)
            return
        }
        cubeFollowers.insert(id)
        if view.layer == nil { view.wantsLayer = true }
        guard let layer = view.layer else { return }
        let frame = unposedFrameInRoot(face.container)
        let box = face.state.box.map { $0.offsetBy(dx: frame.minX, dy: frame.minY) } ?? frame
        let state = face.state
        let pose = { (progress: CGFloat) in self.nativeLayerTransform(CATransform3D(state.transform(face: face.index, at: progress, in: box)), view: view, layer: layer) }
        let transform = pose(state.progress)
        let opacity = state.faceOpacity(face.index, at: state.progress)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !CATransform3DEqualToTransform(layer.transform, transform) { layer.transform = transform }
        if layer.opacity != opacity { layer.opacity = opacity }
        CATransaction.commit()
        let settleFrom = (face.container.renderObject as? LoomLayer).flatMap { renderer.cubeSettles[ObjectIdentifier($0)] }
        if let from = settleFrom {
            layer.add(LoomView.cubeSettleTurn(from: from, to: state.progress, pose: pose), forKey: LoomView.cubeFollowKey)
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = state.faceOpacity(face.index, at: from)
            fade.toValue = opacity
            fade.duration = 0.25
            fade.timingFunction = Renderer.cubeFadeCurve
            layer.add(fade, forKey: LoomView.cubeFadeFollowKey)
        } else if !state.settle {
            layer.removeAnimation(forKey: LoomView.cubeFollowKey)
            layer.removeAnimation(forKey: LoomView.cubeFadeFollowKey)
        }
    }

    static func cubeSettleTurn(from: CGFloat, to: CGFloat, pose: (CGFloat) -> CATransform3D) -> CAKeyframeAnimation {
        let steps = cubeFollowSamples
        let turn = CAKeyframeAnimation(keyPath: "transform")
        turn.values = (0..<steps).map { step in
            let time = (Double(step) + 0.5) / Double(steps)
            return NSValue(caTransform3D: pose(from + (to - from) * CGFloat(LoomResidualCurve.bezier(time, 0.42, 0, 0.58, 1))))
        }
        turn.keyTimes = (0...steps).map { NSNumber(value: Double($0) / Double(steps)) }
        turn.calculationMode = .discrete
        turn.duration = 0.25
        return turn
    }

    func endCubeFollow(_ view: NSView) {
        guard let layer = view.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAnimation(forKey: LoomView.cubeFollowKey)
        layer.removeAnimation(forKey: LoomView.cubeFadeFollowKey)
        layer.transform = CATransform3DIdentity
        layer.opacity = 1
        CATransaction.commit()
    }
}

extension Renderer {
    static let cubeSettleCurve = CAMediaTimingFunction(name: .easeInEaseOut)
    static let cubeFadeCurve = CAMediaTimingFunction(name: .easeOut)

    func applyCube(_ e: Element, _ l: LoomLayer) {
        let id = ObjectIdentifier(l)
        let previous = cubes[id]
        guard let state = LoomCubeState(e.style.cube) else {
            if previous != nil {
                endCube(l)
                for element in LoomCubeGeometry.faces(of: e) {
                    guard let face = element.renderObject as? LoomLayer else { continue }
                    face.transform = CATransform3DIdentity
                    face.opacity = Float(element.style.opacity)
                    face.isDoubleSided = !element.style.hidesBackface
                }
            }
            return
        }
        let half = (state.box?.width ?? l.bounds.width) / 2
        let offset = LoomCubeGeometry.boxOffset(state, center: CGPoint(x: l.bounds.midX, y: l.bounds.midY))
        let settling = state.shouldSettle(from: previous)
        let sublayer = CATransform3D(LoomCubeGeometry.pivoted(LoomCubeGeometry.sublayerTransform(progress: state.progress, direction: state.direction, half: half), dx: offset.dx, dy: offset.dy))
        if !CATransform3DEqualToTransform(l.sublayerTransform, sublayer) { l.sublayerTransform = sublayer }
        if settling {
            let from = previous ?? 0
            cubeSettles[id] = from
            let start = CATransform3D(LoomCubeGeometry.pivoted(LoomCubeGeometry.sublayerTransform(progress: from, direction: state.direction, half: half), dx: offset.dx, dy: offset.dy))
            let settle = CABasicAnimation(keyPath: "sublayerTransform")
            settle.fromValue = NSValue(caTransform3D: start)
            settle.toValue = NSValue(caTransform3D: sublayer)
            settle.duration = 0.25
            settle.timingFunction = Renderer.cubeSettleCurve
            l.add(settle, forKey: "cube")
        } else if !state.settle {
            l.removeAnimation(forKey: "cube")
        }
        cubes[id] = state.progress
        for (i, c) in LoomCubeGeometry.faces(of: e).enumerated() {
            if let face = c.renderObject as? LoomLayer { applyCubeFace(index: i, face, state, animated: settling, from: previous) }
        }
    }

    func endCube(_ l: LoomLayer) {
        cubes[ObjectIdentifier(l)] = nil
        l.removeAnimation(forKey: "cube")
        l.sublayerTransform = CATransform3DIdentity
    }

    func applyCubeFace(_ e: Element, _ l: LoomLayer) {
        guard let (p, i) = LoomCubeGeometry.face(of: e), let state = LoomCubeState(p.style.cube) else { return }
        applyCubeFace(index: i, l, state, animated: false, from: nil)
    }

    private func applyCubeFace(index: Int, _ l: LoomLayer, _ state: LoomCubeState, animated: Bool, from previous: CGFloat?) {
        if l.isDoubleSided { l.isDoubleSided = false }
        let offset = LoomCubeGeometry.boxOffset(state, center: l.position)
        let t = CATransform3D(LoomCubeGeometry.pivoted(LoomCubeGeometry.faceTransform(index: index, width: state.box?.width ?? l.bounds.width, direction: state.direction), dx: offset.dx, dy: offset.dy))
        let opacity = state.faceOpacity(index, at: state.progress)
        if !CATransform3DEqualToTransform(l.transform, t) { l.transform = t }
        let from = previous.map { state.faceOpacity(index, at: $0) } ?? opacity
        if l.modelOpacity != opacity { l.opacity = opacity }
        if animated, from != opacity {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = from
            fade.toValue = opacity
            fade.duration = 0.25
            fade.timingFunction = Renderer.cubeFadeCurve
            l.add(fade, forKey: "cubeFade")
        }
    }
}
