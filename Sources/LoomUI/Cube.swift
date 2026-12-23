import Foundation
import LoomCore
import LoomCoreAnimationCA
import LoomGeometry

extension LoomCubeState {
    func transform(face index: Int, at progress: CGFloat, in box: CGRect) -> LoomTransform3D {
        let local = Renderer.cubeFaceTransform(index: index, width: box.width, direction: direction)
            .concatenating(Renderer.cubeSublayerTransform(progress: progress, direction: direction, half: box.width / 2))
        return Renderer.cubePivoted(local, dx: box.midX, dy: box.midY)
    }
}

extension Renderer {
    static let cubePerspective: LoomTransform3D = {
        var t = LoomTransform3D.identity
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

    static func cubeFaceTransform(index: Int, width: CGFloat, direction: CGFloat) -> LoomTransform3D {
        guard index == 1 else { return .identity }
        var t = LoomTransform3D.identity
        if direction > 0 {
            t = t.translatedBy(x: -width, y: 0, z: 0)
            t = t.rotatedBy(angle: -.pi / 2, x: 0, y: 1, z: 0)
        } else {
            t = t.rotatedBy(angle: .pi / 2, x: 0, y: 1, z: 0)
            t = t.translatedBy(x: width, y: 0, z: 0)
        }
        let d = width / 2
        return cubePivoted(t, dx: d, dy: 0)
    }

    static func cubeSublayerTransform(progress: CGFloat, direction: CGFloat, half: CGFloat) -> LoomTransform3D {
        let rotation = LoomTransform3D(rotationAngle: direction * (.pi / 2) * progress, x: 0, y: 1, z: 0)
        let translation = LoomTransform3D.identity.translatedBy(x: direction * half * progress, y: 0, z: -half * progress)
        return rotation.concatenating(translation).concatenating(Renderer.cubePerspective)
    }

    static func cubePivoted(_ t: LoomTransform3D, dx: CGFloat, dy: CGFloat) -> LoomTransform3D {
        guard dx != 0 || dy != 0 else { return t }
        return LoomTransform3D.identity.translatedBy(x: -dx, y: -dy, z: 0).concatenating(t).concatenating(LoomTransform3D.identity.translatedBy(x: dx, y: dy, z: 0))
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
                    face.transform = .init(LoomTransform3D.identity)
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
        if LoomTransform3D(l.sublayerTransform) != sublayer { l.sublayerTransform = .init(sublayer) }
        if settling {
            let from = previous ?? 0
            cubeSettles[id] = from
            let start = Renderer.cubePivoted(Renderer.cubeSublayerTransform(progress: from, direction: state.direction, half: half), dx: offset.dx, dy: offset.dy)
            Renderer.addCubeSettle(l, from: start, to: sublayer)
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
        l.sublayerTransform = .init(LoomTransform3D.identity)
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
        if LoomTransform3D(l.transform) != t { l.transform = .init(t) }
        let from = previous.map { state.faceOpacity(index, at: $0) } ?? opacity
        if l.modelOpacity != opacity { l.opacity = opacity }
        if animated, from != opacity {
            Renderer.addCubeFade(l, from: from, to: opacity)
        }
    }
}
