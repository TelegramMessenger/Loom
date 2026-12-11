import Foundation
import LoomGeometry
import LoomUICore
import LoomWindows
import UWP
import WindowsFoundation

struct LoomSpill: Equatable {
    var left: CGFloat = 0
    var top: CGFloat = 0
    var right: CGFloat = 0
    var bottom: CGFloat = 0

    init() {}

    init(_ extent: CGRect, around bounds: CGRect) {
        left = max((bounds.minX - extent.minX).rounded(.up), 0)
        top = max((bounds.minY - extent.minY).rounded(.up), 0)
        right = max((extent.maxX - bounds.maxX).rounded(.up), 0)
        bottom = max((extent.maxY - bounds.maxY).rounded(.up), 0)
    }

    func map(_ change: (CGFloat) -> CGFloat) -> LoomSpill {
        var spill = self
        spill.left = change(left)
        spill.top = change(top)
        spill.right = change(right)
        spill.bottom = change(bottom)
        return spill
    }

    func within(_ other: LoomSpill) -> LoomSpill {
        var spill = self
        spill.left = min(left, other.left)
        spill.top = min(top, other.top)
        spill.right = min(right, other.right)
        spill.bottom = min(bottom, other.bottom)
        return spill
    }

    static func extent(of layer: LoomCoreLayer, drawn: Bool) -> CGRect {
        var edges = Edges(layer.layerGeometry.bounds)
        func add(_ layer: LoomCoreLayer, _ matrix: LoomTransform3D, _ blur: CGFloat) {
            let bounds = layer.layerGeometry.bounds
            for rect in (drawn ? [bounds] + drawing(layer) : [bounds]).map({ $0.insetBy(dx: -blur, dy: -blur) }) {
                for corner in [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)] {
                    edges.add(LoomLayerGeometry.convert(corner, by: matrix))
                }
            }
        }
        func descend(_ layer: LoomCoreLayer, _ matrix: LoomTransform3D, _ blur: CGFloat) {
            guard !layer.masksToBounds else { return }
            for sublayer in layer.sublayers ?? [] {
                let inner = sublayer.layerGeometry.matrix(under: layer.layerGeometry).concatenating(matrix)
                let reach = blur + (drawn ? LoomVeil.blurReach(sublayer) : 0)
                add(sublayer, inner, reach)
                descend(sublayer, inner, reach)
            }
        }
        add(layer, .identity, 0)
        descend(layer, .identity, 0)
        return edges.rect
    }

    private static func drawing(_ layer: LoomCoreLayer) -> [CGRect] {
        var rects: [CGRect] = []
        if layer.shadowOpacity > 0 {
            let box = layer.shadowPath.flatMap { $0.isEmpty ? nil : $0.boundingBoxOfPath } ?? layer.layerGeometry.bounds
            let blur = max(layer.shadowRadius, 0) * 3
            rects.append(box.offsetBy(dx: layer.shadowOffset.width, dy: layer.shadowOffset.height).insetBy(dx: -blur, dy: -blur))
        }
        if !layer.masksToBounds, let look = (layer as? LoomCoreShapeLayer)?.shapeLook, let path = look.path, !path.isEmpty {
            let width = look.strokeColor == nil ? 0 : look.lineWidth
            rects.append(path.boundingBoxOfPath.insetBy(dx: -width, dy: -width))
        }
        return rects
    }

    struct Edges {
        private var minX: CGFloat
        private var minY: CGFloat
        private var maxX: CGFloat
        private var maxY: CGFloat

        init(_ rect: CGRect) {
            (minX, minY, maxX, maxY) = (rect.minX, rect.minY, rect.maxX, rect.maxY)
        }

        mutating func add(_ point: CGPoint) {
            guard point.x.isFinite, point.y.isFinite else { return }
            minX = min(minX, point.x)
            minY = min(minY, point.y)
            maxX = max(maxX, point.x)
            maxY = max(maxY, point.y)
        }

        var rect: CGRect { CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY) }
    }
}

struct LoomBlend: Equatable {
    var mode: Int32
    var composites = false

    init?(_ filter: Any?) {
        guard let name = filter as? String, let blend = Self.named[name] else { return nil }
        self = blend
    }

    private init(_ mode: Int32, composites: Bool = false) {
        self.mode = mode
        self.composites = composites
    }

    private static let named: [String: LoomBlend] = [
        "multiplyBlendMode": LoomBlend(0), "screenBlendMode": LoomBlend(1), "darkenBlendMode": LoomBlend(2), "lightenBlendMode": LoomBlend(3),
        "colorBurnBlendMode": LoomBlend(5), "linearBurnBlendMode": LoomBlend(6), "colorDodgeBlendMode": LoomBlend(9), "linearDodgeBlendMode": LoomBlend(10),
        "overlayBlendMode": LoomBlend(11), "softLightBlendMode": LoomBlend(12), "hardLightBlendMode": LoomBlend(13), "differenceBlendMode": LoomBlend(18),
        "exclusionBlendMode": LoomBlend(19), "hueBlendMode": LoomBlend(20), "saturationBlendMode": LoomBlend(21), "colorBlendMode": LoomBlend(22),
        "luminosityBlendMode": LoomBlend(23), "subtractBlendMode": LoomBlend(24), "divideBlendMode": LoomBlend(25),
        "sourceInCompositing": LoomBlend(2, composites: true), "sourceOutCompositing": LoomBlend(4, composites: true), "sourceAtopCompositing": LoomBlend(6, composites: true),
    ]
}

final class LoomVeil {
    struct Kind: Equatable {
        var blurs: Bool
        var masks: Bool
        var blend: LoomBlend?
    }

    let kind: Kind
    let wrapper: ContainerVisual
    let brush: CompositionEffectBrush?
    let top: ContainerVisual
    let holder: ContainerVisual?
    let surfaces: [CompositionVisualSurface]
    private(set) var spill = LoomSpill()
    private(set) var scale: CGFloat = 1
    private let thread: LoomCompositionThread
    private let stage: SpriteVisual
    private let host: ContainerVisual?
    private var held: Visual?
    private var clip: CompositionGeometricClip?
    private var clipped: LoomPath?
    private var clippedEvenOdd = false
    private var deviation: CGFloat?
    private var source: CGRect?
    static let blurLimit: CGFloat = 250
    private static let spillLimit: CGFloat = 2048

    init(_ thread: LoomCompositionThread, _ kind: Kind, stage: SpriteVisual) {
        self.thread = thread
        self.kind = kind
        self.stage = stage
        let compositor = thread.compositor
        var surfaces: [CompositionVisualSurface] = []
        func feed(_ visual: Visual, _ brush: CompositionEffectBrush, _ name: String) {
            let surface = try! compositor.createVisualSurface()!
            surface.sourceVisual = visual
            let source = try! compositor.createSurfaceBrush(surface)!
            source.stretch = .fill
            try! brush.setSourceParameter(name, source)
            surfaces.append(surface)
        }
        if kind.blurs || kind.masks {
            let layer = try! compositor.createLayerVisual()!
            let brush = try! thread.graphics.createLayerBrush(kind.blurs, kind.masks)!
            if kind.masks {
                let outer = try! compositor.createContainerVisual()!
                let host = try! compositor.createContainerVisual()!
                try! outer.children.insertAtTop(host)
                feed(outer, brush, "mask")
                self.host = host
            } else {
                host = nil
            }
            layer.effect = brush
            wrapper = layer
            self.brush = brush
        } else {
            wrapper = try! compositor.createContainerVisual()!
            brush = nil
            host = nil
        }
        if let blend = kind.blend {
            let sprite = try! compositor.createSpriteVisual()!
            let holder = try! compositor.createContainerVisual()!
            let brush = try! thread.graphics.createBlendBrush(blend.mode, blend.composites)!
            try! brush.setSourceParameter("backdrop", compositor.createBackdropBrush())
            try! holder.children.insertAtTop(wrapper)
            feed(holder, brush, "source")
            sprite.brush = brush
            sprite.relativeSizeAdjustment = Vector2(x: 1, y: 1)
            self.holder = holder
            top = sprite
        } else {
            holder = nil
            top = wrapper
        }
        self.surfaces = surfaces
        wrapper.relativeSizeAdjustment = Vector2(x: 1, y: 1)
        stage.relativeSizeAdjustment = Vector2(x: 1, y: 1)
        try! wrapper.children.insertAtTop(stage)
    }

    func hold(_ visual: Visual?) {
        guard let host, held !== visual else { return }
        if let held { try! host.children.remove(held) }
        if let visual { try! host.children.insertAtTop(visual) }
        held = visual
    }

    func shape(_ shape: LoomCoreShapeLayer?, under layer: LoomCoreLayer) {
        guard let shape, let path = shape.shapeLook.path else {
            if clip != nil { wrapper.clip = nil }
            clip = nil
            clipped = nil
            return
        }
        let evenOdd = shape.shapeLook.fillRule == .evenOdd
        if clip == nil || clipped != path || clippedEvenOdd != evenOdd {
            let geometry = try! thread.compositor.createPathGeometry(LoomVisualBacking.compositionPath(path, evenOdd: evenOdd, thread))!
            let created = try! thread.compositor.createGeometricClip(geometry)!
            wrapper.clip = created
            clip = created
            clipped = path
            clippedEvenOdd = evenOdd
        }
        let matrix = shape.layerGeometry.matrix(under: layer.layerGeometry)
        clip!.offset = Vector2(x: Float(matrix.m41 - layer.bounds.origin.x + spill.left), y: Float(matrix.m42 - layer.bounds.origin.y + spill.top))
    }

    static func clipping(_ mask: LoomCoreLayer) -> LoomCoreShapeLayer? {
        guard let shape = mask as? LoomCoreShapeLayer, let path = shape.shapeLook.path, !path.isEmpty,
              shape.shapeLook.fillColor?.alpha == 1, shape.shapeLook.strokeColor == nil || shape.shapeLook.lineWidth <= 0,
              shape.sublayers?.isEmpty != false, shape.mask == nil, shape.filters?.isEmpty != false,
              shape.backgroundColor == nil, shape.contents == nil, shape.borderWidth == 0, shape.shadowOpacity == 0,
              shape.opacity == 1, !shape.isHidden, !shape.masksToBounds, shape.committedAnimations.isEmpty else { return nil }
        let geometry = shape.layerGeometry
        return geometry.transform.isIdentity && !geometry.isGeometryFlipped ? shape : nil
    }

    func measure(_ layer: LoomCoreLayer, scale: CGFloat) -> Bool {
        var changed = scale != self.scale
        self.scale = scale
        let bounds = layer.layerGeometry.bounds
        var next = LoomSpill()
        if brush != nil || kind.blend != nil {
            next = LoomSpill(LoomSpill.extent(of: layer, drawn: true), around: bounds).map { $0 + (kind.blurs ? Self.blurReach(layer) : 0) }
            if kind.masks, !kind.blurs, let mask = layer.mask, !Self.moves(mask) {
                next = next.within(LoomSpill(Self.reach(of: mask, under: layer), around: bounds))
            }
            next = next.map { min($0, Self.spillLimit) }
        }
        if next != spill {
            changed = true
            spill = next
            for visual in holder == nil ? [wrapper] : [wrapper, top] {
                visual.offset = Vector3(x: Float(-next.left), y: Float(-next.top), z: 0)
                visual.size = Vector2(x: Float(next.left + next.right), y: Float(next.top + next.bottom))
            }
            stage.offset = Vector3(x: Float(next.left), y: Float(next.top), z: 0)
            stage.size = Vector2(x: Float(-next.left - next.right), y: Float(-next.top - next.bottom))
        }
        host?.offset = Vector3(x: Float(-bounds.origin.x), y: Float(-bounds.origin.y), z: 0)
        if !surfaces.isEmpty {
            let wanted = CGRect(x: -next.left, y: -next.top, width: bounds.size.width + next.left + next.right, height: bounds.size.height + next.top + next.bottom)
            if source != wanted {
                changed = true
                source = wanted
                holder?.size = Vector2(x: Float(bounds.size.width), y: Float(bounds.size.height))
                for surface in surfaces {
                    surface.sourceOffset = Vector2(x: Float(wanted.origin.x), y: Float(wanted.origin.y))
                    surface.sourceSize = Vector2(x: Float(wanted.size.width), y: Float(wanted.size.height))
                }
            }
        }
        if kind.blurs, let brush {
            let wanted = min(max(layer.blurRadius ?? 0, 0), Self.blurLimit) * scale
            if deviation != wanted {
                changed = true
                deviation = wanted
                try! brush.properties.insertScalar("Blur.BlurAmount", Float(wanted))
            }
        }
        return changed
    }

    func refresh(_ layer: LoomCoreLayer) {
        deviation = nil
        source = nil
        _ = measure(layer, scale: scale)
    }

    private static func reach(of mask: LoomCoreLayer, under layer: LoomCoreLayer) -> CGRect {
        let extent = LoomSpill.extent(of: mask, drawn: true)
        let matrix = mask.layerGeometry.matrix(under: layer.layerGeometry)
        var edges: LoomSpill.Edges?
        for corner in [CGPoint(x: extent.minX, y: extent.minY), CGPoint(x: extent.maxX, y: extent.minY), CGPoint(x: extent.minX, y: extent.maxY), CGPoint(x: extent.maxX, y: extent.maxY)] {
            let point = LoomLayerGeometry.convert(corner, by: matrix)
            guard point.x.isFinite, point.y.isFinite else { continue }
            if edges == nil { edges = LoomSpill.Edges(CGRect(origin: point, size: .zero)) }
            edges!.add(point)
        }
        return edges?.rect ?? layer.layerGeometry.bounds
    }

    private static func moves(_ layer: LoomCoreLayer) -> Bool {
        !layer.committedAnimations.isEmpty || layer.sublayers?.contains(where: moves) == true || layer.mask.map(moves) == true
    }

    static func blurReach(_ layer: LoomCoreLayer) -> CGFloat {
        guard layer.filters?.isEmpty == false else { return 0 }
        var largest = max(layer.blurRadius ?? 0, 0)
        func visit(_ animation: LoomCAAnimation) {
            if let group = animation as? LoomAnimationGroup {
                group.animations?.forEach(visit)
                return
            }
            guard LoomPresented.path(animation) == LoomCoreLayer.blurPath else { return }
            var values: [Any?] = []
            if let basic = animation as? LoomBasicAnimation { values = [basic.fromValue, basic.toValue] }
            if let frames = animation as? LoomKeyframeAnimation { values = frames.values ?? [] }
            for value in values { largest = max(largest, CGFloat(LoomPresented.number(value) ?? 0)) }
        }
        layer.committedAnimations.forEach(visit)
        return (min(largest, blurLimit) * 3).rounded(.up)
    }
}
