import AppKit
import LoomCore

extension LoomCubeState {
    func transform(face index: Int, at progress: CGFloat, in box: CGRect) -> CATransform3D {
        let local = CATransform3DConcat(Renderer.cubeFaceTransform(index: index, width: box.width, direction: direction),
                                        Renderer.cubeSublayerTransform(progress: progress, direction: direction, half: box.width / 2))
        return CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-box.midX, -box.midY, 0), local), CATransform3DMakeTranslation(box.midX, box.midY, 0))
    }
}

extension Renderer {
    static let cubeSettleCurve = CAMediaTimingFunction(name: .easeInEaseOut)
    static let cubeFadeCurve = CAMediaTimingFunction(name: .easeOut)
    static let cubePerspective: CATransform3D = {
        var t = CATransform3DIdentity
        t.m34 = 1.0 / -3500
        return t
    }()

    static func cubeContainer(of e: Element) -> Element? {
        var node = e
        for _ in 0..<3 {
            guard let p = node.parent else { return nil }
            if p.style.cube != .null { return p }
            guard p.renderObject == nil, p.kind == .forEach || (p.kind == .group && p.children.count == 1) else { return nil }
            node = p
        }
        return nil
    }

    static func cubeFaces(of container: Element) -> [Element] {
        var faces: [Element] = []
        for child in container.children {
            let rows = child.kind == .forEach && child.renderObject == nil ? child.children : [child]
            for row in rows {
                faces.append(row.kind == .group && row.children.count == 1 && row.renderObject == nil ? row.children[0] : row)
                if faces.count == 2 { return faces }
            }
        }
        return faces
    }

    static func cubeFace(of e: Element) -> (container: Element, index: Int)? {
        guard let container = cubeContainer(of: e), let index = cubeFaces(of: container).firstIndex(where: { $0 === e }) else { return nil }
        return (container, index)
    }

    static func cubeFaceTransform(index: Int, width: CGFloat, direction: CGFloat) -> CATransform3D {
        guard index == 1 else { return CATransform3DIdentity }
        var t = CATransform3DMakeTranslation(0, 0, 0)
        if direction > 0 {
            t = CATransform3DTranslate(t, -width, 0, 0)
            t = CATransform3DRotate(t, -.pi / 2, 0, 1, 0)
        } else {
            t = CATransform3DRotate(t, .pi / 2, 0, 1, 0)
            t = CATransform3DTranslate(t, width, 0, 0)
        }
        let d = width / 2
        return CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-d, 0, 0), t), CATransform3DMakeTranslation(d, 0, 0))
    }

    static func cubeSublayerTransform(progress: CGFloat, direction: CGFloat, half: CGFloat) -> CATransform3D {
        let rotation = CATransform3DMakeRotation(direction * (.pi / 2) * progress, 0, 1, 0)
        let translation = CATransform3DMakeTranslation(direction * half * progress, 0, -half * progress)
        return CATransform3DConcat(CATransform3DConcat(rotation, translation), Renderer.cubePerspective)
    }

    static func cubePivoted(_ t: CATransform3D, dx: CGFloat, dy: CGFloat) -> CATransform3D {
        guard dx != 0 || dy != 0 else { return t }
        return CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-dx, -dy, 0), t), CATransform3DMakeTranslation(dx, dy, 0))
    }

    private static func cubeBoxOffset(_ state: LoomCubeState, center: CGPoint) -> CGVector {
        guard let box = state.box else { return .zero }
        return CGVector(dx: box.midX - center.x, dy: box.midY - center.y)
    }

    func applyCube(_ e: Element, _ l: LoomLayer) {
        let id = ObjectIdentifier(l)
        let previous = cubes[id]
        guard let state = LoomCubeState(e.style.cube) else {
            if previous != nil {
                endCube(l)
                for element in Renderer.cubeFaces(of: e) {
                    guard let face = element.renderObject as? LoomLayer else { continue }
                    face.transform = CATransform3DIdentity
                    face.opacity = Float(element.style.opacity)
                    face.isDoubleSided = !element.style.hidesBackface
                }
            }
            return
        }
        let half = (state.box?.width ?? l.bounds.width) / 2
        let offset = Renderer.cubeBoxOffset(state, center: CGPoint(x: l.bounds.midX, y: l.bounds.midY))
        let settling = state.shouldSettle(from: previous)
        let sublayer = Renderer.cubePivoted(Renderer.cubeSublayerTransform(progress: state.progress, direction: state.direction, half: half), dx: offset.dx, dy: offset.dy)
        if !CATransform3DEqualToTransform(l.sublayerTransform, sublayer) { l.sublayerTransform = sublayer }
        if settling {
            let from = previous ?? 0
            cubeSettles[id] = from
            let start = Renderer.cubePivoted(Renderer.cubeSublayerTransform(progress: from, direction: state.direction, half: half), dx: offset.dx, dy: offset.dy)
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
        for (i, c) in Renderer.cubeFaces(of: e).enumerated() {
            if let face = c.renderObject as? LoomLayer { applyCubeFace(index: i, face, state, animated: settling, from: previous) }
        }
    }

    func endCube(_ l: LoomLayer) {
        cubes[ObjectIdentifier(l)] = nil
        l.removeAnimation(forKey: "cube")
        l.sublayerTransform = CATransform3DIdentity
    }

    func applyCubeFace(_ e: Element, _ l: LoomLayer) {
        guard let (p, i) = Renderer.cubeFace(of: e), let state = LoomCubeState(p.style.cube) else { return }
        applyCubeFace(index: i, l, state, animated: false, from: nil)
    }

    private func applyCubeFace(index: Int, _ l: LoomLayer, _ state: LoomCubeState, animated: Bool, from previous: CGFloat?) {
        if l.isDoubleSided { l.isDoubleSided = false }
        let offset = Renderer.cubeBoxOffset(state, center: l.position)
        let t = Renderer.cubePivoted(Renderer.cubeFaceTransform(index: index, width: state.box?.width ?? l.bounds.width, direction: state.direction), dx: offset.dx, dy: offset.dy)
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
