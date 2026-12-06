import Foundation
import LoomGeometry
import LoomUICore
import UWP
import WindowsFoundation

final class LoomVisualBacking: LoomLayerBacking {
    let visual: SpriteVisual
    private let thread: LoomCompositionThread
    private weak var owner: LoomVisualBacking?
    private var container: ContainerVisual?
    private(set) var placed: [LoomVisualBacking] = []
    private var depth: CGFloat = 0
    private var clipped = false
    private var shown: LoomLayerGeometry?
    private(set) var background: CompositionColorBrush?
    private var animations: LoomVisualAnimations?
    private static let sRGB = LoomColorSpace(name: LoomColorSpace.sRGB)!

    private static let everything: LoomLayerChanges = [.geometry, .opacity, .hidden, .masksToBounds, .doubleSided, .look, .sublayers, .animations]

    private init(thread: LoomCompositionThread) {
        self.thread = thread
        visual = try! thread.compositor.createSpriteVisual()
    }

    static func bind(_ layer: LoomCoreLayer, on thread: LoomCompositionThread) -> LoomVisualBacking {
        if let backing = layer.backing as? LoomVisualBacking { return backing }
        let backing = LoomVisualBacking(thread: thread)
        layer.bind(backing)
        backing.apply(layer, everything)
        return backing
    }

    func layerDidCommit(_ layer: LoomCoreLayer, changes: LoomLayerChanges) {
        apply(layer, changes)
    }

    func apply(_ layer: LoomCoreLayer, _ changes: LoomLayerChanges) {
        if changes.contains(.geometry) { place(layer) }
        if changes.contains(.opacity) { visual.opacity = layer.opacity }
        if changes.contains(.hidden) { visual.isVisible = !layer.isHidden }
        if changes.contains(.doubleSided) { visual.backfaceVisibility = layer.isDoubleSided ? .visible : .hidden }
        if changes.contains(.masksToBounds) { clip(layer.masksToBounds) }
        if changes.contains(.look) { paint(layer.backgroundColor) }
        if changes.contains(.sublayers) || changes.contains(.geometry) && !placed.isEmpty && layer.layerGeometry.sublayerMatrix != nil { arrange(layer) }
        animate(layer, changes)
        if changes.contains(.timing) || changes.contains(.animations) && !layer.committedAnimations.isEmpty { thread.frames.needsAdvance() }
        if changes.contains(.timing) {
            for sublayer in layer.sublayers ?? [] { (sublayer.backing as? LoomVisualBacking)?.retime(sublayer) }
        }
    }

    private func animate(_ layer: LoomCoreLayer, _ changes: LoomLayerChanges) {
        if animations == nil {
            guard changes.contains(.animations) || changes.contains(.timing), !layer.committedAnimations.isEmpty else { return }
            animations = LoomVisualAnimations(backing: self, thread: thread)
        }
        animations!.update(layer, changes)
        if animations!.isIdle { animations = nil }
    }

    private func retime(_ layer: LoomCoreLayer) {
        animate(layer, .timing)
        for sublayer in layer.sublayers ?? [] { (sublayer.backing as? LoomVisualBacking)?.retime(sublayer) }
    }

    private func place(_ layer: LoomCoreLayer) {
        let geometry = layer.layerGeometry
        let old = shown
        shown = geometry
        if old?.bounds.size != geometry.bounds.size {
            visual.size = Vector2(x: Float(geometry.bounds.size.width), y: Float(geometry.bounds.size.height))
        }
        if old?.anchorPoint != geometry.anchorPoint {
            visual.anchorPoint = Vector2(x: Float(geometry.anchorPoint.x), y: Float(geometry.anchorPoint.y))
        }
        if old?.position != geometry.position || old?.zPosition != geometry.zPosition {
            visual.offset = Vector3(x: Float(geometry.position.x), y: Float(geometry.position.y), z: Float(geometry.zPosition))
        }
        let own = Self.ownTransform(geometry)
        if old.map(Self.ownTransform) != own {
            visual.transformMatrix = Self.matrix(own)
        }
        if let container, old.map(Self.sublayerSpace) != Self.sublayerSpace(geometry) {
            container.transformMatrix = Self.matrix(Self.sublayerSpace(geometry))
        }
        guard let parent = layer.superlayer, let owner, owner === parent.backing as? LoomVisualBacking else { return }
        let moved = Self.depth(of: layer, under: parent)
        if moved != depth {
            depth = moved
            owner.arrange(parent)
        }
    }

    private func clip(_ masks: Bool) {
        guard masks != clipped else { return }
        clipped = masks
        visual.clip = masks ? try! thread.compositor.createInsetClip() : nil
    }

    private func paint(_ color: LoomCGColor?) {
        guard let value = color.flatMap(Self.color) else {
            if background != nil {
                visual.brush = nil
                background = nil
            }
            return
        }
        if let background {
            background.color = value
        } else {
            let brush = try! thread.compositor.createColorBrush(value)!
            visual.brush = brush
            background = brush
        }
    }

    static func color(_ color: LoomCGColor) -> UWP.Color? {
        guard let components = color.converted(to: sRGB, intent: .defaultIntent, options: nil)?.components, components.count == 4 else { return nil }
        func byte(_ value: CGFloat) -> UInt8 { UInt8((min(max(value, 0), 1) * 255).rounded()) }
        return UWP.Color(a: byte(components[3]), r: byte(components[0]), g: byte(components[1]), b: byte(components[2]))
    }

    private func arrange(_ layer: LoomCoreLayer) {
        var ordered: [(backing: LoomVisualBacking, depth: CGFloat)] = []
        for sublayer in layer.sublayers ?? [] {
            let backing = Self.bind(sublayer, on: thread)
            backing.depth = Self.depth(of: sublayer, under: layer)
            ordered.append((backing, backing.depth))
        }
        if ordered.count > 1, !ordered.allSatisfy({ $0.depth == ordered[0].depth }) {
            ordered = ordered.enumerated().sorted { ($0.element.depth, $0.offset) < ($1.element.depth, $1.offset) }.map(\.element)
        }
        if ordered.count == placed.count, zip(ordered, placed).allSatisfy({ $0.backing === $1 }) { return }
        let children = sublayerContainer(layer).children!
        for backing in placed where !ordered.contains(where: { $0.backing === backing }) {
            try! children.remove(backing.visual)
            backing.owner = nil
        }
        placed = placed.filter { $0.owner === self }
        for (index, entry) in ordered.enumerated() {
            let backing = entry.backing
            if index < placed.count, placed[index] === backing { continue }
            if let previous = backing.owner {
                previous.release(backing)
            }
            if index == 0 {
                try! children.insertAtBottom(backing.visual)
            } else {
                try! children.insertAbove(backing.visual, placed[index - 1].visual)
            }
            backing.owner = self
            placed.insert(backing, at: index)
        }
    }

    private func release(_ child: LoomVisualBacking) {
        guard let index = placed.firstIndex(where: { $0 === child }) else { return }
        placed.remove(at: index)
        try! container!.children.remove(child.visual)
        child.owner = nil
    }

    private func sublayerContainer(_ layer: LoomCoreLayer) -> ContainerVisual {
        if let container { return container }
        let created = try! thread.compositor.createContainerVisual()!
        created.transformMatrix = Self.matrix(Self.sublayerSpace(layer.layerGeometry))
        try! visual.children.insertAtTop(created)
        container = created
        return created
    }

    var sublayerContainer: ContainerVisual? { container }

    static func ownTransform(_ geometry: LoomLayerGeometry) -> LoomTransform3D {
        let size = geometry.bounds.size
        var m = LoomTransform3D.identity
        if !geometry.transform.isIdentity || geometry.anchorPointZ != 0 {
            let x = geometry.anchorPoint.x * size.width, y = geometry.anchorPoint.y * size.height
            m = geometry.transform
                .translatedBy(x: -x, y: -y, z: -geometry.anchorPointZ)
                .concatenating(LoomTransform3D(translationX: x, y: y, z: 0))
        }
        guard geometry.isGeometryFlipped else { return m }
        var flip = LoomTransform3D(scaleX: 1, y: -1, z: 1)
        flip.m42 = size.height
        return flip.concatenating(m)
    }

    static func sublayerSpace(_ geometry: LoomLayerGeometry) -> LoomTransform3D {
        let origin = geometry.bounds.origin
        var m = (geometry.sublayerMatrix ?? .identity).concatenating(LoomTransform3D(translationX: -origin.x, y: -origin.y, z: 0))
        m.m13 = 0
        m.m23 = 0
        m.m33 = 0
        m.m43 = 0
        return m
    }

    private static func depth(of layer: LoomCoreLayer, under parent: LoomCoreLayer) -> CGFloat {
        let geometry = layer.layerGeometry
        let center = CGPoint(x: geometry.bounds.midX, y: geometry.bounds.midY)
        return LoomLayerGeometry.depth(of: center, by: geometry.matrix(under: parent.layerGeometry))
    }

    static func matrix(_ m: LoomTransform3D) -> Matrix4x4 {
        Matrix4x4(
            m11: Float(m.m11), m12: Float(m.m12), m13: Float(m.m13), m14: Float(m.m14),
            m21: Float(m.m21), m22: Float(m.m22), m23: Float(m.m23), m24: Float(m.m24),
            m31: Float(m.m31), m32: Float(m.m32), m33: Float(m.m33), m34: Float(m.m34),
            m41: Float(m.m41), m42: Float(m.m42), m43: Float(m.m43), m44: Float(m.m44)
        )
    }
}
