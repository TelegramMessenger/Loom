import Foundation
import LoomGeometry
import LoomGraphics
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
    private var fill: SpriteVisual?
    private(set) var fillClip: LoomRoundedClip?
    private(set) var maskClip: LoomRoundedClip?
    private var edge: ShapeVisual?
    private(set) var stroke: CompositionSpriteShape?
    private(set) var edgeGeometry: CompositionRoundedRectangleGeometry?
    private(set) var edgeColor: CompositionColorBrush?
    private var outlined: Outline?
    private(set) var outlineObjects = 0
    private var shown: LoomLayerGeometry?
    private(set) var background: CompositionColorBrush?
    private var animations: LoomVisualAnimations?
    private static let sRGB = LoomColorSpace(name: LoomColorSpace.sRGB)!

    private struct Outline: Equatable {
        var size: CGSize
        var radius: CGFloat
        var corners: LoomCACornerMask
        var masks: Bool
        var border: CGFloat
        var hasBorderColor: Bool
        var animatesRadius: Bool
        var animatesBorder: Bool

        var rounded: Bool { (radius > 0 || animatesRadius) && !corners.isEmpty }
        var edged: Bool { hasBorderColor && (border > 0 || animatesBorder) }
    }

    static let allCorners: LoomCACornerMask = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]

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
        if changes.contains(.look) { paint(layer.backgroundColor) }
        if changes.contains(.look) || changes.contains(.geometry) || changes.contains(.masksToBounds) || changes.contains(.animations) { outline(layer) }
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

    private func paint(_ color: LoomCGColor?) {
        let host = fill ?? visual
        guard let value = color.flatMap(Self.color) else {
            if background != nil {
                host.brush = nil
                background = nil
            }
            return
        }
        if let background {
            background.color = value
        } else {
            let brush = try! thread.compositor.createColorBrush(value)!
            host.brush = brush
            background = brush
        }
    }

    var maskedCorners: LoomCACornerMask { outlined?.corners ?? [] }

    func reshape(_ layer: LoomCoreLayer) {
        outline(layer, force: true)
    }

    private func outline(_ layer: LoomCoreLayer, force: Bool = false) {
        let size = layer.bounds.size
        let color = layer.borderColor.flatMap(Self.color)
        var animatesRadius = false, animatesBorder = false
        Self.paths(layer.committedAnimations) { path in
            if path == "cornerRadius" { animatesRadius = true }
            if path == "borderWidth" { animatesBorder = true }
        }
        let shape = Outline(
            size: size,
            radius: min(max(layer.cornerRadius, 0), min(size.width, size.height) / 2),
            corners: layer.maskedCorners,
            masks: layer.masksToBounds,
            border: min(max(layer.borderWidth, 0), min(size.width, size.height) / 2),
            hasBorderColor: color != nil,
            animatesRadius: animatesRadius,
            animatesBorder: animatesBorder
        )
        if let color { edgeColor?.color = color }
        guard force || shape != outlined else { return }
        let old = outlined
        outlined = shape
        if shape.rounded != (old?.rounded ?? false) { refill(shape.rounded) }
        let whole = shape.corners.isSuperset(of: Self.allCorners)
        if let fill, fillClip?.whole != whole {
            let clip = LoomRoundedClip(thread.compositor, whole: whole)
            fill.clip = clip.clip
            fillClip = clip
            outlineObjects += 1
        }
        fillClip?.place(shape.size, shape.radius, shape.corners)
        let roundedMask = shape.masks && shape.rounded
        if shape.masks != (old?.masks ?? false) || roundedMask != (maskClip != nil) || roundedMask && maskClip?.whole != whole {
            maskClip = roundedMask ? LoomRoundedClip(thread.compositor, whole: whole) : nil
            visual.clip = maskClip?.clip ?? (shape.masks ? try! thread.compositor.createInsetClip() : nil)
            outlineObjects += 1
        }
        maskClip?.place(shape.size, shape.radius, shape.corners)
        if shape.edged, let color {
            frame(shape, color)
        } else if let edge {
            try! visual.children.remove(edge)
            self.edge = nil
            stroke = nil
            edgeGeometry = nil
            edgeColor = nil
            outlineObjects += 1
        }
    }

    private static func paths(_ animations: [LoomCAAnimation], _ visit: (String) -> Void) {
        for animation in animations {
            if let group = animation as? LoomAnimationGroup {
                paths(group.animations ?? [], visit)
            } else if let path = LoomPresented.path(animation) {
                visit(path)
            }
        }
    }

    private func refill(_ rounded: Bool) {
        outlineObjects += 1
        if rounded {
            let created = try! thread.compositor.createSpriteVisual()!
            created.relativeSizeAdjustment = Vector2(x: 1, y: 1)
            try! visual.children.insertAtBottom(created)
            fill = created
            if let background {
                visual.brush = nil
                created.brush = background
            }
        } else if let created = fill {
            try! visual.children.remove(created)
            fill = nil
            fillClip = nil
            if let background { visual.brush = background }
        }
    }

    private func frame(_ shape: Outline, _ color: UWP.Color) {
        let compositor = thread.compositor
        if edge == nil {
            let created = try! compositor.createShapeVisual()!
            created.relativeSizeAdjustment = Vector2(x: 1, y: 1)
            try! visual.children.insertAtTop(created)
            edge = created
            let brush = try! compositor.createColorBrush(color)!
            let sprite = try! compositor.createSpriteShape()!
            sprite.strokeBrush = brush
            sprite.strokeMiterLimit = 10
            created.shapes.append(sprite)
            stroke = sprite
            edgeColor = brush
            outlineObjects += 1
        }
        let half = shape.border / 2
        stroke!.strokeThickness = Float(shape.border)
        guard !shape.rounded || shape.corners.isSuperset(of: Self.allCorners) else {
            if edgeGeometry != nil {
                edgeGeometry = nil
                outlineObjects += 1
            }
            stroke!.geometry = try! compositor.createPathGeometry(path(shape))
            return
        }
        if edgeGeometry == nil {
            let geometry = try! compositor.createRoundedRectangleGeometry()!
            stroke!.geometry = geometry
            edgeGeometry = geometry
            outlineObjects += 1
        }
        let geometry = edgeGeometry!
        geometry.offset = Vector2(x: Float(half), y: Float(half))
        geometry.size = Vector2(x: Float(shape.size.width - shape.border), y: Float(shape.size.height - shape.border))
        let r = Float(shape.rounded ? max(shape.radius - half, 0) : 0)
        geometry.cornerRadius = Vector2(x: r, y: r)
    }

    private func path(_ shape: Outline) -> CompositionPath {
        let half = shape.border / 2
        let (left, top) = (half, half)
        let (right, bottom) = (shape.size.width - half, shape.size.height - half)
        func r(_ corner: LoomCACornerMask) -> CGFloat { shape.corners.contains(corner) ? max(shape.radius - half, 0) : 0 }
        let k = 0.4477152502
        let builder = try! thread.graphics.createPathBuilder()!
        func move(_ x: CGFloat, _ y: CGFloat) { try! builder.moveTo(Float(x), Float(y)) }
        func line(_ x: CGFloat, _ y: CGFloat) { try! builder.lineTo(Float(x), Float(y)) }
        func arc(_ c1x: CGFloat, _ c1y: CGFloat, _ c2x: CGFloat, _ c2y: CGFloat, _ x: CGFloat, _ y: CGFloat) {
            try! builder.cubicTo(Float(c1x), Float(c1y), Float(c2x), Float(c2y), Float(x), Float(y))
        }
        let tl = r(.layerMinXMinYCorner), tr = r(.layerMaxXMinYCorner), br = r(.layerMaxXMaxYCorner), bl = r(.layerMinXMaxYCorner)
        move(left + tl, top)
        line(right - tr, top)
        arc(right - tr * k, top, right, top + tr * k, right, top + tr)
        line(right, bottom - br)
        arc(right, bottom - br * k, right - br * k, bottom, right - br, bottom)
        line(left + bl, bottom)
        arc(left + bl * k, bottom, left, bottom - bl * k, left, bottom - bl)
        line(left, top + tl)
        arc(left, top + tl * k, left + tl * k, top, left + tl, top)
        try! builder.close()
        return try! builder.build(false)!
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
        if let edge {
            try! visual.children.insertBelow(created, edge)
        } else {
            try! visual.children.insertAtTop(created)
        }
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

final class LoomRoundedClip {
    let clip: CompositionClip
    let whole: Bool
    let rectangle: RectangleClip?
    let geometry: CompositionRoundedRectangleGeometry?

    init(_ compositor: Compositor, whole: Bool) {
        self.whole = whole
        if whole {
            let geometry = try! compositor.createRoundedRectangleGeometry()!
            clip = try! compositor.createGeometricClip(geometry)!
            self.geometry = geometry
            rectangle = nil
        } else {
            let rectangle = try! compositor.createRectangleClip()!
            clip = rectangle
            self.rectangle = rectangle
            geometry = nil
        }
    }

    func place(_ size: CGSize, _ radius: CGFloat, _ corners: LoomCACornerMask) {
        if let geometry {
            geometry.size = Vector2(x: Float(size.width), y: Float(size.height))
            geometry.cornerRadius = Vector2(x: Float(radius), y: Float(radius))
            return
        }
        guard let rectangle else { return }
        rectangle.right = Float(size.width)
        rectangle.bottom = Float(size.height)
        func round(_ corner: LoomCACornerMask) -> Vector2 {
            let r = Float(corners.contains(corner) ? radius : 0)
            return Vector2(x: r, y: r)
        }
        rectangle.topLeftRadius = round(.layerMinXMinYCorner)
        rectangle.topRightRadius = round(.layerMaxXMinYCorner)
        rectangle.bottomRightRadius = round(.layerMaxXMaxYCorner)
        rectangle.bottomLeftRadius = round(.layerMinXMaxYCorner)
    }
}
