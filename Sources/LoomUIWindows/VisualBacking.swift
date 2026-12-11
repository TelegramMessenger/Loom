import Foundation
import LoomGeometry
import LoomUICore
import LoomWindows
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
    private var tint: SpriteVisual?
    private var backdrop: CompositionEffectBrush?
    private var backdropFilter: LoomBackdropFilter?
    private(set) var fillClip: LoomRoundedClip?
    private(set) var maskClip: LoomRoundedClip?
    private var edge: ShapeVisual?
    private var picture: SpriteVisual?
    private var grade: SpriteVisual?
    private var gradeClip: LoomRoundedClip?
    private(set) var linearBrush: CompositionLinearGradientBrush?
    private(set) var radialBrush: CompositionRadialGradientBrush?
    private(set) var gradeStops: [CompositionColorGradientStop] = []
    private(set) var gradeModel: [Stop] = []
    private var gradeInset: CompositionClip?
    private var stretch: ContainerVisual?
    private(set) var wheel: SpriteVisual?
    private(set) var wheelSpan: CGFloat = 0
    private var wheelCanvas: Canvas?
    private var wheelStops: [Stop] = []
    private var wheelPixels = 0
    private static let wheelDensity: CGFloat = 2
    private static let wheelLimit = 1024
    private(set) var drawn: Drawn?
    private var pictureBrush: CompositionSurfaceBrush?
    private var canvas: Canvas?
    private var pictured: AnyObject?
    private var picturedWidth = 0
    private var picturedHeight = 0
    private(set) var stroke: CompositionSpriteShape?
    private(set) var edgeGeometry: CompositionRoundedRectangleGeometry?
    private(set) var edgeColor: CompositionColorBrush?
    private var outlined: Outline?
    private(set) var outlineObjects = 0
    private var body: SpriteVisual?
    private(set) var shade: LoomShade?
    private var stage: SpriteVisual?
    private(set) var veil: LoomVeil?
    private var mask: LoomVisualBacking?
    private weak var masked: LoomVisualBacking?
    private weak var layer: LoomCoreLayer?
    private var unsettled = false
    private static var shadedCount = 0
    private static var veiled: [Weak] = []
    private static var settling: [LoomVisualBacking] = []
    private var shown: LoomLayerGeometry?
    private(set) var background: CompositionColorBrush?
    private var animations: LoomVisualAnimations?
    private static let sRGB = LoomColorSpace(name: LoomColorSpace.sRGB)!

    struct Drawn {
        let visual: ShapeVisual
        let fill: CompositionSpriteShape
        let stroke: CompositionSpriteShape
        let fillGeometry: CompositionPathGeometry
        let strokeGeometry: CompositionPathGeometry
        var path: LoomCGPath?
        var evenOdd = false
        var fillBrush: CompositionColorBrush?
        var strokeBrush: CompositionColorBrush?
    }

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

    private static let everything: LoomLayerChanges = [.geometry, .opacity, .hidden, .masksToBounds, .doubleSided, .look, .sublayers, .contents, .shape, .gradient, .backdrop, .mask, .filters, .animations]

    private init(thread: LoomCompositionThread) {
        self.thread = thread
        visual = try! thread.compositor.createSpriteVisual()
    }

    deinit {
        for backing in placed { try? container?.children.remove(backing.visual) }
        veil?.hold(nil)
        if shade != nil { Self.shadedCount -= 1 }
    }

    static func bind(_ layer: LoomCoreLayer, on thread: LoomCompositionThread) -> LoomVisualBacking {
        if let backing = layer.backing as? LoomVisualBacking { return backing }
        let backing = LoomVisualBacking(thread: thread)
        backing.layer = layer
        layer.bind(backing)
        backing.apply(layer, everything)
        return backing
    }

    static func redraw(_ layer: LoomCoreLayer) {
        guard let backing = layer.backing as? LoomVisualBacking else { return }
        backing.pictured = nil
        backing.wheelStops = []
        backing.apply(layer, [.contents, .gradient])
        for sublayer in layer.sublayers ?? [] { redraw(sublayer) }
        if let mask = layer.mask { redraw(mask) }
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
        if let gradient = layer as? LoomCoreGradientLayer, changes.contains(.gradient) || wheel != nil && changes.contains(.geometry) { grade(gradient) }
        if let shape = layer as? LoomCoreShapeLayer, changes.contains(.shape) || drawn != nil && changes.contains(.geometry) { draw(shape) }
        if changes.contains(.contents) || changes.contains(.look) { show(layer) } else if picture != nil, changes.contains(.geometry) { lay(layer) }
        if changes.contains(.look) || changes.contains(.animations) { shadow(layer) }
        let frosted = changes.contains(.backdrop) && frost(layer.backdropFilter)
        if frosted || changes.contains(.look) || changes.contains(.geometry) || changes.contains(.masksToBounds) || changes.contains(.animations) { outline(layer, force: frosted) }
        if changes.contains(.sublayers) || changes.contains(.geometry) && !placed.isEmpty && layer.layerGeometry.sublayerMatrix != nil { arrange(layer) }
        if veil != nil || changes.contains(.mask) && layer.mask != nil || changes.contains(.filters) && (layer.filters != nil || layer.compositingFilter != nil) { unsettle() }
        let spills = !changes.isDisjoint(with: [.geometry, .sublayers, .masksToBounds])
        if !Self.veiled.isEmpty || spills && Self.shadedCount > 0 {
            var backing: LoomVisualBacking? = self
            while let current = backing {
                if current.veil != nil || current.mask != nil || current.shade != nil { current.unsettle() }
                backing = current.owner ?? current.masked
            }
        }
        if layer.isHostRoot, changes.contains(.look) {
            for entry in Self.veiled { entry.backing?.unsettle() }
        }
        animate(layer, changes)
        if changes.contains(.timing) || changes.contains(.animations) && !layer.committedAnimations.isEmpty { thread.frames.needsAdvance() }
        if changes.contains(.timing) {
            for sublayer in layer.sublayers ?? [] { (sublayer.backing as? LoomVisualBacking)?.retime(sublayer) }
            if let mask = layer.mask { (mask.backing as? LoomVisualBacking)?.retime(mask) }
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
        if let mask = layer.mask { (mask.backing as? LoomVisualBacking)?.retime(mask) }
    }

    private func place(_ layer: LoomCoreLayer) {
        let geometry = Self.shownGeometry(layer)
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

    private var base: SpriteVisual { stage ?? visual }

    private var content: SpriteVisual { body ?? base }

    private func paint(_ color: LoomCGColor?) {
        let host = tint ?? fill ?? content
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

    private func frost(_ filter: LoomBackdropFilter?) -> Bool {
        guard filter != backdropFilter else { return false }
        if let filter {
            if backdrop == nil || filter.saturation != backdropFilter?.saturation || filter.brightness != backdropFilter?.brightness || filter.behindWindow != backdropFilter?.behindWindow {
                let brush = try! thread.graphics.createBackdropBrush(Float(filter.saturation), Float(filter.brightness))!
                try! brush.setSourceParameter("backdrop", filter.behindWindow ? thread.compositor.createHostBackdropBrush() : thread.compositor.createBackdropBrush())
                backdrop = brush
                outlineObjects += 1
            }
            try! backdrop!.properties.insertScalar("Blur.BlurAmount", Float(min(max(filter.radius, 0), LoomVeil.blurLimit)))
        } else {
            backdrop = nil
        }
        backdropFilter = filter
        return true
    }

    var maskedCorners: LoomCACornerMask { outlined?.corners ?? [] }

    func reshape(_ layer: LoomCoreLayer) {
        outline(layer, force: true)
        shadow(layer)
        veil?.refresh(layer)
        if let shape = layer as? LoomCoreShapeLayer { draw(shape) }
        if let gradient = layer as? LoomCoreGradientLayer { grade(gradient) }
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
        refill(shape.rounded || backdrop != nil)
        let whole = shape.corners.isSuperset(of: Self.allCorners)
        if let fill, !shape.rounded, fillClip != nil {
            fill.clip = nil
            fillClip = nil
            outlineObjects += 1
        }
        if let fill, shape.rounded, fillClip?.whole != whole {
            let clip = LoomRoundedClip(thread.compositor, whole: whole)
            fill.clip = clip.clip
            fillClip = clip
            outlineObjects += 1
        }
        fillClip?.place(shape.size, shape.radius, shape.corners)
        clipGrade()
        let roundedMask = shape.masks && shape.rounded
        if shape.masks != (old?.masks ?? false) || roundedMask != (maskClip != nil) || roundedMask && maskClip?.whole != whole {
            maskClip = roundedMask ? LoomRoundedClip(thread.compositor, whole: whole) : nil
            content.clip = maskClip?.clip ?? (shape.masks ? try! thread.compositor.createInsetClip() : nil)
            outlineObjects += 1
        }
        maskClip?.place(shape.size, shape.radius, shape.corners)
        if shape.edged, let color {
            frame(shape, color)
        } else if let edge {
            try! content.children.remove(edge)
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

    private func shadow(_ layer: LoomCoreLayer) {
        var animatesOpacity = false
        if layer.shadowOpacity <= 0 { Self.paths(layer.committedAnimations) { if $0 == "shadowOpacity" { animatesOpacity = true } } }
        let color = layer.shadowOpacity > 0 || animatesOpacity ? layer.shadowColor.flatMap(Self.color) : nil
        guard let color else {
            if shade != nil { unshade() }
            return
        }
        if shade == nil { enshade(layer) }
        shade!.style(color, opacity: layer.shadowOpacity, radius: layer.shadowRadius, offset: layer.shadowOffset)
        if shade!.trace(layer.shadowPath, thread) { shade!.measure(layer) }
    }

    private func enshade(_ layer: LoomCoreLayer) {
        let compositor = thread.compositor
        let created = try! compositor.createSpriteVisual()!
        created.relativeSizeAdjustment = Vector2(x: 1, y: 1)
        Self.move(parts, from: base, to: created)
        let made = LoomShade(compositor, content: created)
        _ = made.trace(layer.shadowPath, thread)
        try! base.children.insertAtTop(made.sprite)
        try! base.children.insertAtTop(created)
        body = created
        shade = made
        Self.shadedCount += 1
        outlineObjects += 1
        made.measure(layer)
    }

    private func unshade() {
        guard let body, let shade else { return }
        try! base.children.remove(shade.sprite)
        try! base.children.remove(body)
        Self.move(parts, from: body, to: base)
        self.body = nil
        self.shade = nil
        Self.shadedCount -= 1
        outlineObjects += 1
    }

    private var parts: [Visual] { [fill, grade, picture, drawn?.visual, container, edge].compactMap { $0 } }

    private static func move(_ children: [Visual], from old: SpriteVisual, to new: SpriteVisual) {
        new.brush = old.brush
        new.clip = old.clip
        old.brush = nil
        old.clip = nil
        for child in children {
            try! old.children.remove(child)
            try! new.children.insertAtTop(child)
        }
    }

    private struct Weak {
        weak var backing: LoomVisualBacking?
    }

    private func unsettle() {
        guard !unsettled else { return }
        unsettled = true
        Self.settling.append(self)
    }

    static func settle() {
        while !settling.isEmpty {
            let backings = settling
            settling = []
            for backing in backings {
                backing.unsettled = false
                guard let layer = backing.layer else { continue }
                backing.cover(layer)
                backing.shade?.measure(layer)
            }
        }
    }

    private func cover(_ layer: LoomCoreLayer) {
        let masking = layer.mask
        wear(masking)
        let blend = LoomBlend(layer.compositingFilter)
        guard masking != nil || layer.blurRadius != nil || blend != nil else {
            uncover()
            if animations != nil { animate(layer, .animations) }
            return
        }
        let shape = masking.flatMap(LoomVeil.clipping)
        let kind = LoomVeil.Kind(blurs: layer.blurRadius != nil, masks: masking != nil && shape == nil, blend: blend)
        if veil?.kind != kind { uncover(for: kind) }
        let veil = veil!
        veil.hold(mask?.visual)
        let changed = veil.measure(layer, scale: Self.scale(of: layer))
        veil.shape(shape, under: layer)
        if changed, animations != nil {
            outlineObjects += 1
            animate(layer, .animations)
        }
    }

    private func wear(_ layer: LoomCoreLayer?) {
        let next = layer.map { Self.bind($0, on: thread) }
        guard next !== mask else { return }
        veil?.hold(nil)
        mask?.masked = nil
        mask = next
        guard let next else { return }
        next.owner?.release(next)
        next.masked?.takeOff()
        next.masked = self
    }

    private func takeOff() {
        veil?.hold(nil)
        mask?.masked = nil
        mask = nil
    }

    private func uncover(for kind: LoomVeil.Kind? = nil) {
        let standing = stage
        if let veil, let standing {
            veil.hold(nil)
            try! veil.wrapper.children.remove(standing)
            try! visual.children.remove(veil.top)
        }
        let children: [Visual] = shade.map { [$0.sprite, body!] } ?? parts
        if let kind {
            if standing == nil {
                let created = try! thread.compositor.createSpriteVisual()!
                Self.move(children, from: visual, to: created)
                stage = created
                Self.veiled.removeAll { $0.backing == nil }
                Self.veiled.append(Weak(backing: self))
            }
            let made = LoomVeil(thread, kind, stage: stage!)
            try! visual.children.insertAtTop(made.top)
            veil = made
        } else {
            guard let standing else { return }
            Self.move(children, from: standing, to: visual)
            stage = nil
            veil = nil
            Self.veiled.removeAll { $0.backing == nil || $0.backing === self }
        }
        outlineObjects += 1
    }

    private static func scale(of layer: LoomCoreLayer) -> CGFloat {
        var top = layer
        while let next = top.superlayer ?? (top.backing as? LoomVisualBacking)?.masked?.layer { top = next }
        return top.isHostRoot && top.contentsScale > 0 ? top.contentsScale : 1
    }

    private func show(_ layer: LoomCoreLayer) {
        let contents = layer.contents as AnyObject?
        if let image = contents as? LoomCoreImage, image.drawing == nil {
            if pictured !== image {
                guard let pixels = image.premultipliedBGRA() else { return unshow() }
                let target = canvas ?? (try! thread.graphics.createCanvas()!)
                try! target.uploadPixels(pixels, Int32(image.width), Int32(image.height), Int32(image.width * 4))
                canvas = target
                pictured = image
                picturedWidth = image.width
                picturedHeight = image.height
            }
        } else if let drawing = contents as? LoomDrawing ?? (contents as? LoomCoreImage)?.drawing {
            if pictured !== drawing {
                let target = canvas ?? (try! thread.graphics.createCanvas()!)
                LoomDrawingReplay.draw(drawing, into: target, thread)
                canvas = target
                pictured = drawing
                picturedWidth = drawing.width
                picturedHeight = drawing.height
            }
        } else {
            return unshow()
        }
        if picture == nil {
            let compositor = thread.compositor
            let sprite = try! compositor.createSpriteVisual()!
            let brush = try! compositor.createSurfaceBrush(canvas!.surface)!
            brush.stretch = .fill
            sprite.brush = brush
            if let below = grade ?? fill {
                try! content.children.insertAbove(sprite, below)
            } else {
                try! content.children.insertAtBottom(sprite)
            }
            picture = sprite
            pictureBrush = brush
        }
        lay(layer)
    }

    struct Stop: Equatable {
        let offset: Float
        let color: UWP.Color

        static func == (a: Stop, b: Stop) -> Bool {
            a.offset == b.offset && a.color.a == b.color.a && a.color.r == b.color.r && a.color.g == b.color.g && a.color.b == b.color.b
        }
    }

    private static func stops(_ look: LoomGradientLook) -> [Stop] {
        guard let colors = look.colors, !colors.isEmpty else { return [] }
        if colors.count == 1 { return [Stop(offset: 0, color: UWP.Color(a: 255, r: 0, g: 0, b: 0))] }
        var stops: [Stop] = []
        stops.reserveCapacity(colors.count)
        for (i, item) in colors.enumerated() {
            guard let value = (item as? LoomCGColor).flatMap(color) else { return [] }
            let offset: Double
            if let locations = look.locations {
                offset = i < locations.count ? locations[i].doubleValue : 1
            } else {
                offset = Double(i) / Double(colors.count - 1)
            }
            stops.append(Stop(offset: Float(offset), color: value))
        }
        return stops
    }

    private func grade(_ layer: LoomCoreGradientLayer) {
        let look = layer.gradientLook
        let stops = Self.stops(look)
        guard !stops.isEmpty, look.type == .axial || look.type == .radial || look.type == .conic else { return ungrade() }
        let compositor = thread.compositor
        if grade == nil {
            let sprite = try! compositor.createSpriteVisual()!
            sprite.relativeSizeAdjustment = Vector2(x: 1, y: 1)
            if let fill {
                try! content.children.insertAbove(sprite, fill)
            } else {
                try! content.children.insertAtBottom(sprite)
            }
            grade = sprite
            outlineObjects += 1
        }
        if look.type == .conic {
            if grade!.brush != nil {
                grade!.brush = nil
                linearBrush = nil
                radialBrush = nil
                gradeStops = []
                outlineObjects += 1
            }
            spin(look, stops, layer.bounds.size)
            gradeModel = stops
            clipGrade()
            return
        }
        if stretch != nil { unspin() }
        clipGrade()
        let brush: CompositionGradientBrush
        if look.type == .radial {
            let radial = radialBrush ?? (try! compositor.createRadialGradientBrush()!)
            radial.ellipseCenter = Vector2(x: Float(look.startPoint.x), y: Float(look.startPoint.y))
            radial.ellipseRadius = Vector2(x: Float(abs(look.endPoint.x - look.startPoint.x)), y: Float(abs(look.endPoint.y - look.startPoint.y)))
            brush = radial
            if radialBrush == nil {
                radialBrush = radial
                linearBrush = nil
                gradeStops = []
            }
        } else {
            let linear = linearBrush ?? (try! compositor.createLinearGradientBrush()!)
            linear.startPoint = Vector2(x: Float(look.startPoint.x), y: Float(look.startPoint.y))
            linear.endPoint = Vector2(x: Float(look.endPoint.x), y: Float(look.endPoint.y))
            brush = linear
            if linearBrush == nil {
                linearBrush = linear
                radialBrush = nil
                gradeStops = []
            }
        }
        if gradeStops.count == stops.count {
            for (stop, wanted) in zip(gradeStops, stops) {
                stop.offset = wanted.offset
                stop.color = wanted.color
            }
        } else {
            brush.colorStops.clear()
            gradeStops = stops.map { try! compositor.createColorGradientStop($0.offset, $0.color)! }
            for stop in gradeStops { brush.colorStops.append(stop) }
            outlineObjects += 1
        }
        gradeModel = stops
        if grade!.brush !== brush {
            grade!.brush = brush
            outlineObjects += 1
        }
    }

    private func spin(_ look: LoomGradientLook, _ stops: [Stop], _ size: CGSize) {
        let compositor = thread.compositor
        if stretch == nil {
            let container = try! compositor.createContainerVisual()!
            let sprite = try! compositor.createSpriteVisual()!
            try! container.children.insertAtTop(sprite)
            try! grade!.children.insertAtTop(container)
            stretch = container
            wheel = sprite
            outlineObjects += 1
        }
        let start = look.startPoint
        var reach: CGFloat = 0
        for corner in [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 1)] {
            reach = max(reach, ((corner.x - start.x) * (corner.x - start.x) + (corner.y - start.y) * (corner.y - start.y)).squareRoot())
        }
        let span = 2 * reach
        let pixels = max(2, min(Self.wheelLimit, Int((span * max(size.width, size.height) * Self.wheelDensity).rounded(.up))))
        if wheelStops != stops || wheelPixels != pixels {
            let canvas = wheelCanvas ?? (try! thread.graphics.createCanvas()!)
            try! canvas.uploadPixels(Self.conic(stops, pixels), Int32(pixels), Int32(pixels), Int32(pixels * 4))
            if wheelCanvas == nil {
                let brush = try! compositor.createSurfaceBrush(canvas.surface)!
                brush.stretch = .fill
                wheel!.brush = brush
                wheelCanvas = canvas
            }
            wheelStops = stops
            wheelPixels = pixels
        }
        stretch!.scale = Vector3(x: Float(size.width), y: Float(size.height), z: 1)
        wheelSpan = span
        wheel!.size = Vector2(x: Float(span), y: Float(span))
        wheel!.centerPoint = Vector3(x: Float(span / 2), y: Float(span / 2), z: 0)
        wheel!.offset = Vector3(x: Float(start.x - span / 2), y: Float(start.y - span / 2), z: 0)
        wheel!.rotationAngle = Float(atan2(look.endPoint.y - start.y, look.endPoint.x - start.x))
    }

    private func unspin() {
        guard let stretch, let grade else { return }
        try! grade.children.remove(stretch)
        self.stretch = nil
        wheel = nil
        wheelCanvas = nil
        wheelStops = []
        wheelPixels = 0
        outlineObjects += 1
    }

    private static func conic(_ stops: [Stop], _ pixels: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: pixels * pixels * 4)
        let half = Double(pixels) / 2
        let turn = 2 * Double.pi
        for y in 0..<pixels {
            let dy = Double(y) + 0.5 - half
            for x in 0..<pixels {
                var angle = atan2(dy, Double(x) + 0.5 - half)
                if angle < 0 { angle += turn }
                let t = Float(angle / turn)
                var upper = 0
                while upper < stops.count, stops[upper].offset < t { upper += 1 }
                let a: UWP.Color, b: UWP.Color, f: Float
                if upper == 0 {
                    (a, b, f) = (stops[0].color, stops[0].color, 0)
                } else if upper == stops.count {
                    (a, b, f) = (stops[upper - 1].color, stops[upper - 1].color, 0)
                } else {
                    let low = stops[upper - 1], high = stops[upper]
                    let width = high.offset - low.offset
                    (a, b, f) = (low.color, high.color, width > 0 ? (t - low.offset) / width : 1)
                }
                func mix(_ p: UInt8, _ q: UInt8) -> Float { Float(p) + (Float(q) - Float(p)) * f }
                let alpha = mix(a.a, b.a)
                let i = (y * pixels + x) * 4
                bytes[i] = UInt8((mix(a.b, b.b) * alpha / 255).rounded())
                bytes[i + 1] = UInt8((mix(a.g, b.g) * alpha / 255).rounded())
                bytes[i + 2] = UInt8((mix(a.r, b.r) * alpha / 255).rounded())
                bytes[i + 3] = UInt8(alpha.rounded())
            }
        }
        return bytes
    }

    private func ungrade() {
        guard let grade else { return }
        try! content.children.remove(grade)
        self.grade = nil
        gradeClip = nil
        gradeInset = nil
        stretch = nil
        wheel = nil
        wheelCanvas = nil
        wheelStops = []
        wheelPixels = 0
        linearBrush = nil
        radialBrush = nil
        gradeStops = []
        gradeModel = []
        outlineObjects += 1
    }

    private func clipGrade() {
        guard let grade else { return }
        guard let shape = outlined, shape.rounded else {
            if gradeClip != nil || (gradeInset != nil) != (stretch != nil) {
                gradeInset = stretch != nil ? try! thread.compositor.createInsetClip() : nil
                grade.clip = gradeInset
                gradeClip = nil
                outlineObjects += 1
            }
            return
        }
        gradeInset = nil
        let whole = shape.corners.isSuperset(of: Self.allCorners)
        if gradeClip?.whole != whole {
            let clip = LoomRoundedClip(thread.compositor, whole: whole)
            grade.clip = clip.clip
            gradeClip = clip
            outlineObjects += 1
        }
        gradeClip!.place(shape.size, shape.radius, shape.corners)
    }

    private func lay(_ layer: LoomCoreLayer) {
        guard let picture, pictured != nil else { return }
        let gravity = layer.contentsGravity
        if gravity == .resize {
            picture.relativeSizeAdjustment = Vector2(x: 1, y: 1)
            picture.size = Vector2(x: 0, y: 0)
            picture.offset = Vector3(x: 0, y: 0, z: 0)
            return
        }
        let bounds = layer.bounds.size
        let pixels = CGSize(width: CGFloat(picturedWidth), height: CGFloat(picturedHeight))
        let size: CGSize
        switch gravity {
        case .resizeAspect, .resizeAspectFill:
            let across = bounds.width / pixels.width, down = bounds.height / pixels.height
            let k = gravity == .resizeAspect ? min(across, down) : max(across, down)
            size = CGSize(width: pixels.width * k, height: pixels.height * k)
        default:
            let scale = layer.contentsScale > 0 ? layer.contentsScale : 1
            size = CGSize(width: pixels.width / scale, height: pixels.height / scale)
        }
        picture.relativeSizeAdjustment = Vector2(x: 0, y: 0)
        picture.size = Vector2(x: Float(size.width), y: Float(size.height))
        let across: CGFloat, down: CGFloat
        switch gravity {
        case .left, .topLeft, .bottomLeft: across = 0
        case .right, .topRight, .bottomRight: across = 1
        default: across = 0.5
        }
        switch gravity {
        case .bottom, .bottomLeft, .bottomRight: down = 0
        case .top, .topLeft, .topRight: down = 1
        default: down = 0.5
        }
        picture.offset = Vector3(x: Float((bounds.width - size.width) * across), y: Float((bounds.height - size.height) * down), z: 0)
    }

    private func draw(_ layer: LoomCoreShapeLayer) {
        let look = layer.shapeLook
        guard let path = look.path, !path.isEmpty, look.fillColor != nil || look.strokeColor != nil && look.lineWidth > 0 else {
            if let drawn {
                try! content.children.remove(drawn.visual)
                outlineObjects += 1
            }
            drawn = nil
            return
        }
        let compositor = thread.compositor
        if drawn == nil {
            let visual = try! compositor.createShapeVisual()!
            let fill = try! compositor.createSpriteShape()!
            let stroke = try! compositor.createSpriteShape()!
            let fillGeometry = try! compositor.createPathGeometry()!
            let strokeGeometry = try! compositor.createPathGeometry()!
            fill.geometry = fillGeometry
            stroke.geometry = strokeGeometry
            visual.shapes.append(fill)
            visual.shapes.append(stroke)
            if let below = picture ?? self.fill {
                try! content.children.insertAbove(visual, below)
            } else {
                try! content.children.insertAtBottom(visual)
            }
            drawn = Drawn(visual: visual, fill: fill, stroke: stroke, fillGeometry: fillGeometry, strokeGeometry: strokeGeometry)
            outlineObjects += 1
        }
        let evenOdd = look.fillRule == .evenOdd
        if drawn!.path != path || drawn!.evenOdd != evenOdd {
            let built = Self.compositionPath(path, evenOdd: evenOdd, thread)
            drawn!.fillGeometry.path = built
            drawn!.strokeGeometry.path = built
            drawn!.path = path
            drawn!.evenOdd = evenOdd
        }
        if let color = look.fillColor.flatMap(Self.color) {
            if let brush = drawn!.fillBrush {
                brush.color = color
            } else {
                drawn!.fillBrush = try! compositor.createColorBrush(color)!
                drawn!.fill.fillBrush = drawn!.fillBrush
                outlineObjects += 1
            }
        } else if drawn!.fillBrush != nil {
            drawn!.fill.fillBrush = nil
            drawn!.fillBrush = nil
            outlineObjects += 1
        }
        if let color = look.strokeColor.flatMap(Self.color) {
            if let brush = drawn!.strokeBrush {
                brush.color = color
            } else {
                drawn!.strokeBrush = try! compositor.createColorBrush(color)!
                drawn!.stroke.strokeBrush = drawn!.strokeBrush
                outlineObjects += 1
            }
        } else if drawn!.strokeBrush != nil {
            drawn!.stroke.strokeBrush = nil
            drawn!.strokeBrush = nil
            outlineObjects += 1
        }
        let parts = drawn!
        parts.stroke.strokeThickness = Float(look.lineWidth)
        parts.stroke.strokeMiterLimit = Float(max(look.miterLimit, 1))
        let cap: CompositionStrokeCap = look.lineCap == .round ? .round : look.lineCap == .square ? .square : .flat
        parts.stroke.strokeStartCap = cap
        parts.stroke.strokeEndCap = cap
        parts.stroke.strokeDashCap = cap
        parts.stroke.strokeLineJoin = look.lineJoin == .round ? .round : look.lineJoin == .bevel ? .bevel : .miterOrBevel
        let dashes = parts.stroke.strokeDashArray!
        dashes.clear()
        for dash in look.lineDashPattern ?? [] { dashes.append(Float(dash.doubleValue)) }
        parts.stroke.strokeDashOffset = Float(look.lineDashPhase)
        parts.strokeGeometry.trimStart = Float(min(max(look.strokeStart, 0), 1))
        parts.strokeGeometry.trimEnd = Float(min(max(look.strokeEnd, 0), 1))
        let box = path.boundingBoxOfPath
        let margin = look.strokeColor == nil ? 1 : (look.lineWidth / 2) * max(look.miterLimit, 1.5) + 1
        let reach = box.insetBy(dx: -margin, dy: -margin).integral
        parts.visual.offset = Vector3(x: Float(reach.minX), y: Float(reach.minY), z: 0)
        parts.visual.size = Vector2(x: Float(reach.width), y: Float(reach.height))
        parts.fill.offset = Vector2(x: Float(-reach.minX), y: Float(-reach.minY))
        parts.stroke.offset = parts.fill.offset
    }

    static func compositionPath(_ path: LoomCGPath, evenOdd: Bool, _ thread: LoomCompositionThread) -> CompositionPath {
        let builder = try! thread.graphics.createPathBuilder()!
        path.forEachElement { element in
            let p = element.points
            switch element.type {
            case .moveToPoint: try! builder.moveTo(Float(p[0].x), Float(p[0].y))
            case .addLineToPoint: try! builder.lineTo(Float(p[0].x), Float(p[0].y))
            case .addQuadCurveToPoint: try! builder.quadTo(Float(p[0].x), Float(p[0].y), Float(p[1].x), Float(p[1].y))
            case .addCurveToPoint: try! builder.cubicTo(Float(p[0].x), Float(p[0].y), Float(p[1].x), Float(p[1].y), Float(p[2].x), Float(p[2].y))
            case .closeSubpath: try! builder.close()
            }
        }
        return try! builder.build(evenOdd)!
    }

    private func unshow() {
        if let picture { try! content.children.remove(picture) }
        picture = nil
        pictureBrush = nil
        canvas = nil
        pictured = nil
    }

    private func refill(_ apart: Bool) {
        if apart, fill == nil {
            let created = try! thread.compositor.createSpriteVisual()!
            created.relativeSizeAdjustment = Vector2(x: 1, y: 1)
            try! content.children.insertAtBottom(created)
            fill = created
            content.brush = nil
            created.brush = background
            outlineObjects += 1
        } else if !apart, let created = fill {
            try! content.children.remove(created)
            created.brush = nil
            if let tint {
                tint.brush = nil
                self.tint = nil
            }
            fill = nil
            fillClip = nil
            content.brush = background
            outlineObjects += 1
            return
        }
        guard let fill else { return }
        if let backdrop {
            if tint == nil {
                let created = try! thread.compositor.createSpriteVisual()!
                created.relativeSizeAdjustment = Vector2(x: 1, y: 1)
                try! fill.children.insertAtTop(created)
                fill.brush = nil
                created.brush = background
                tint = created
                outlineObjects += 1
            }
            if fill.brush !== backdrop { fill.brush = backdrop }
        } else if let tint {
            try! fill.children.remove(tint)
            tint.brush = nil
            self.tint = nil
            fill.brush = background
            outlineObjects += 1
        }
    }

    private func frame(_ shape: Outline, _ color: UWP.Color) {
        let compositor = thread.compositor
        if edge == nil {
            let created = try! compositor.createShapeVisual()!
            created.relativeSizeAdjustment = Vector2(x: 1, y: 1)
            try! content.children.insertAtTop(created)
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
            backing.masked?.takeOff()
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
            try! content.children.insertBelow(created, edge)
        } else {
            try! content.children.insertAtTop(created)
        }
        container = created
        return created
    }

    var sublayerContainer: ContainerVisual? { container }

    static func shownGeometry(_ layer: LoomCoreLayer) -> LoomLayerGeometry {
        var geometry = layer.layerGeometry
        if layer.isHostRoot { geometry.isGeometryFlipped.toggle() }
        return geometry
    }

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

final class LoomShade {
    let sprite: SpriteVisual
    let shadow: DropShadow
    let surface: CompositionVisualSurface
    private(set) var margins = LoomSpill()
    private let content: Visual
    private var path: LoomPath?
    private var outline: (holder: ContainerVisual, visual: ShapeVisual, shape: CompositionSpriteShape)?

    init(_ compositor: Compositor, content: Visual) {
        self.content = content
        sprite = try! compositor.createSpriteVisual()!
        sprite.relativeSizeAdjustment = Vector2(x: 1, y: 1)
        sprite.brush = try! compositor.createColorBrush(UWP.Color(a: 0, r: 0, g: 0, b: 0))
        surface = try! compositor.createVisualSurface()!
        surface.sourceVisual = content
        let mask = try! compositor.createSurfaceBrush(surface)!
        mask.stretch = .fill
        shadow = try! compositor.createDropShadow()!
        shadow.mask = mask
        sprite.shadow = shadow
    }

    func style(_ color: UWP.Color, opacity: Float, radius: CGFloat, offset: CGSize) {
        let alpha = UInt8((Float(color.a) * min(max(opacity, 0), 1)).rounded())
        shadow.color = UWP.Color(a: alpha, r: color.r, g: color.g, b: color.b)
        shadow.blurRadius = Float(max(radius, 0) * 3)
        shadow.offset = Vector3(x: Float(offset.width), y: Float(offset.height), z: 0)
    }

    func trace(_ next: LoomPath?, _ thread: LoomCompositionThread) -> Bool {
        guard next != path else { return false }
        path = next
        guard let next else {
            outline = nil
            surface.sourceVisual = content
            return true
        }
        let compositor = thread.compositor
        if outline == nil {
            let holder = try! compositor.createContainerVisual()!
            let visual = try! compositor.createShapeVisual()!
            let shape = try! compositor.createSpriteShape()!
            shape.fillBrush = try! compositor.createColorBrush(UWP.Color(a: 255, r: 0, g: 0, b: 0))
            visual.shapes.append(shape)
            try! holder.children.insertAtTop(visual)
            outline = (holder, visual, shape)
            surface.sourceVisual = holder
        }
        outline!.shape.geometry = try! compositor.createPathGeometry(LoomVisualBacking.compositionPath(next, evenOdd: false, thread))
        return true
    }

    func measure(_ layer: LoomCoreLayer) {
        let geometry = layer.layerGeometry
        let origin = geometry.bounds.origin
        var extent = LoomSpill.Edges(geometry.bounds)
        if let path, !path.isEmpty {
            let box = path.boundingBoxOfPath
            extent.add(CGPoint(x: box.minX, y: box.minY))
            extent.add(CGPoint(x: box.maxX, y: box.maxY))
        }
        let next = LoomSpill(path == nil ? LoomSpill.extent(of: layer, drawn: false) : extent.rect, around: geometry.bounds)
        let size = geometry.bounds.size
        if next != margins {
            margins = next
            sprite.offset = Vector3(x: Float(-next.left), y: Float(-next.top), z: 0)
            sprite.size = Vector2(x: Float(next.left + next.right), y: Float(next.top + next.bottom))
            surface.sourceOffset = Vector2(x: Float(-next.left), y: Float(-next.top))
        }
        surface.sourceSize = Vector2(x: Float(size.width + next.left + next.right), y: Float(size.height + next.top + next.bottom))
        if let outline {
            outline.visual.offset = Vector3(x: Float(-next.left), y: Float(-next.top), z: 0)
            outline.visual.size = Vector2(x: Float(size.width + next.left + next.right), y: Float(size.height + next.top + next.bottom))
            outline.shape.offset = Vector2(x: Float(next.left - origin.x), y: Float(next.top - origin.y))
        }
    }
}
