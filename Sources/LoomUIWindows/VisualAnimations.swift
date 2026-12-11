import Foundation
import LoomGeometry
import LoomUICore
import UWP
import WindowsFoundation

final class LoomVisualAnimations {
    private unowned let backing: LoomVisualBacking
    private let thread: LoomCompositionThread
    private var drivers: [LoomAnimationDriver] = []
    private var used: [LoomAnimationDriver] = []
    private var opacityText: String?
    private var offsetText: String?
    private var sizeText: String?
    private var originText: String?
    private var colorText: String?
    private var transformText: String?
    private var anchorText: String?
    private var lookTexts: [String: String] = [:]
    private var lookTargets: [String: (target: CompositionObject, property: String)] = [:]
    private var outlineObjects = -1
    private var reshapes = false
    private let scratch: LoomExpressionScratch

    private struct ShapeChannels {
        var strokeStart: LoomAnimatedChannel
        var strokeEnd: LoomAnimatedChannel
        var lineWidth: LoomAnimatedChannel
        var miterLimit: LoomAnimatedChannel
        var dashPhase: LoomAnimatedChannel
        var fillModel: LoomColorValue?
        var fill: [LoomAnimatedChannel]?
        var strokeModel: LoomColorValue?
        var stroke: [LoomAnimatedChannel]?

        init(_ layer: LoomCoreShapeLayer) {
            let look = layer.shapeLook
            strokeStart = LoomAnimatedChannel(Double(look.strokeStart))
            strokeEnd = LoomAnimatedChannel(Double(look.strokeEnd))
            lineWidth = LoomAnimatedChannel(Double(look.lineWidth))
            miterLimit = LoomAnimatedChannel(Double(look.miterLimit))
            dashPhase = LoomAnimatedChannel(Double(look.lineDashPhase))
            fillModel = look.fillColor.flatMap(LoomPresented.color)
            fill = fillModel.map { [$0.red, $0.green, $0.blue, $0.alpha].map(LoomAnimatedChannel.init) }
            strokeModel = look.strokeColor.flatMap(LoomPresented.color)
            stroke = strokeModel.map { [$0.red, $0.green, $0.blue, $0.alpha].map(LoomAnimatedChannel.init) }
        }

        mutating func settle(_ scratch: LoomExpressionScratch) {
            strokeStart.settle(scratch)
            strokeEnd.settle(scratch)
            lineWidth.settle(scratch)
            miterLimit.settle(scratch)
            dashPhase.settle(scratch)
            if fill != nil { for index in fill!.indices { fill![index].settle(scratch) } }
            if stroke != nil { for index in stroke!.indices { stroke![index].settle(scratch) } }
        }
    }

    private struct GradientChannels {
        var start: [LoomAnimatedChannel]
        var end: [LoomAnimatedChannel]
        var colorModel: [LoomColorValue]
        var colors: [[LoomAnimatedChannel]]
        var locationModel: [Double]
        var locations: [LoomAnimatedChannel]

        init?(_ layer: LoomCoreLayer, _ stops: [LoomVisualBacking.Stop]) {
            guard let layer = layer as? LoomCoreGradientLayer, stops.count > 1 else { return nil }
            let look = layer.gradientLook
            guard let colors = LoomCoreGradientLayer.colorValues(look.colors), colors.count == stops.count else { return nil }
            start = [look.startPoint.x, look.startPoint.y].map { LoomAnimatedChannel(Double($0)) }
            end = [look.endPoint.x, look.endPoint.y].map { LoomAnimatedChannel(Double($0)) }
            colorModel = colors
            self.colors = colors.map { [$0.red, $0.green, $0.blue, $0.alpha].map(LoomAnimatedChannel.init) }
            locationModel = stops.map { Double($0.offset) }
            locations = locationModel.map(LoomAnimatedChannel.init)
        }

        mutating func settle(_ scratch: LoomExpressionScratch) {
            for index in 0..<2 {
                start[index].settle(scratch)
                end[index].settle(scratch)
            }
            for stop in colors.indices {
                for index in 0..<4 { colors[stop][index].settle(scratch) }
            }
            for index in locations.indices { locations[index].settle(scratch) }
        }
    }

    private struct Channels {
        var opacity: LoomAnimatedChannel
        var x: LoomAnimatedChannel
        var y: LoomAnimatedChannel
        var z: LoomAnimatedChannel
        var bounds: [LoomAnimatedChannel]
        var color: [LoomAnimatedChannel]?
        var transform: LoomTransformChannel
        var anchor: [LoomAnimatedChannel]
        var sublayer: LoomTransformChannel
        var radius: LoomAnimatedChannel
        var border: LoomAnimatedChannel
        var borderModel: LoomColorValue?
        var borderColor: [LoomAnimatedChannel]?
        var shadowOpacity: LoomAnimatedChannel
        var shadowRadius: LoomAnimatedChannel
        var shadowOffset: [LoomAnimatedChannel]
        var shadowModel: LoomColorValue?
        var shadowColor: [LoomAnimatedChannel]?
        var blur: LoomAnimatedChannel
        var shape: ShapeChannels?
        var gradient: GradientChannels?

        mutating func settle(_ scratch: LoomExpressionScratch) {
            opacity.settle(scratch)
            x.settle(scratch)
            y.settle(scratch)
            z.settle(scratch)
            for index in bounds.indices { bounds[index].settle(scratch) }
            if color != nil { for index in color!.indices { color![index].settle(scratch) } }
            transform.settle(scratch)
            for index in anchor.indices { anchor[index].settle(scratch) }
            sublayer.settle(scratch)
            radius.settle(scratch)
            border.settle(scratch)
            if borderColor != nil { for index in borderColor!.indices { borderColor![index].settle(scratch) } }
            shadowOpacity.settle(scratch)
            shadowRadius.settle(scratch)
            for index in shadowOffset.indices { shadowOffset[index].settle(scratch) }
            if shadowColor != nil { for index in shadowColor!.indices { shadowColor![index].settle(scratch) } }
            blur.settle(scratch)
            shape?.settle(scratch)
            gradient?.settle(scratch)
        }
    }

    init(backing: LoomVisualBacking, thread: LoomCompositionThread) {
        self.backing = backing
        self.thread = thread
        scratch = LoomExpressionScratch(thread: thread)
    }

    var isIdle: Bool { drivers.isEmpty && !reshapes && opacityText == nil && offsetText == nil && sizeText == nil && originText == nil && colorText == nil && transformText == nil && anchorText == nil && lookTexts.isEmpty }

    func update(_ layer: LoomCoreLayer, _ changes: LoomLayerChanges) {
        guard changes.contains(.animations) || changes.contains(.timing)
            || changes.contains(.opacity) && opacityText != nil
            || changes.contains(.geometry) && (offsetText != nil || sizeText != nil || originText != nil || transformText != nil || anchorText != nil)
            || changes.contains(.sublayers) && reshapes
            || changes.contains(.look) && colorText != nil
            || !lookTexts.isEmpty && (changes.contains(.look) || changes.contains(.shape) || changes.contains(.gradient) || changes.contains(.masksToBounds) || changes.contains(.geometry) || backing.outlineObjects != outlineObjects) else { return }
        rebuild(layer)
    }

    func rebuild(_ layer: LoomCoreLayer) {
        let geometry = LoomVisualBacking.shownGeometry(layer)
        let bounds = geometry.bounds
        let model = layer.backgroundColor.flatMap(LoomPresented.color)
        var channels = Channels(
            opacity: LoomAnimatedChannel(Double(layer.opacity)),
            x: LoomAnimatedChannel(Double(geometry.position.x)),
            y: LoomAnimatedChannel(Double(geometry.position.y)),
            z: LoomAnimatedChannel(Double(geometry.zPosition)),
            bounds: [bounds.origin.x, bounds.origin.y, bounds.size.width, bounds.size.height].map { LoomAnimatedChannel(Double($0)) },
            color: model.map { [$0.red, $0.green, $0.blue, $0.alpha].map(LoomAnimatedChannel.init) },
            transform: LoomTransformChannel(geometry.transform),
            anchor: [geometry.anchorPoint.x, geometry.anchorPoint.y, geometry.anchorPointZ].map { LoomAnimatedChannel(Double($0)) },
            sublayer: LoomTransformChannel(geometry.sublayerTransform),
            radius: LoomAnimatedChannel(Double(layer.cornerRadius)),
            border: LoomAnimatedChannel(Double(layer.borderWidth)),
            borderModel: layer.borderColor.flatMap(LoomPresented.color),
            borderColor: layer.borderColor.flatMap(LoomPresented.color).map { [$0.red, $0.green, $0.blue, $0.alpha].map(LoomAnimatedChannel.init) },
            shadowOpacity: LoomAnimatedChannel(Double(layer.shadowOpacity)),
            shadowRadius: LoomAnimatedChannel(Double(layer.shadowRadius)),
            shadowOffset: [layer.shadowOffset.width, layer.shadowOffset.height].map { LoomAnimatedChannel(Double($0)) },
            shadowModel: layer.shadowColor.flatMap(LoomPresented.color),
            shadowColor: layer.shadowColor.flatMap(LoomPresented.color).map { [$0.red, $0.green, $0.blue, $0.alpha].map(LoomAnimatedChannel.init) },
            blur: LoomAnimatedChannel(Double(layer.blurRadius ?? 0)),
            shape: (layer as? LoomCoreShapeLayer).map(ShapeChannels.init),
            gradient: GradientChannels(layer, backing.gradeModel)
        )
        let previous = used
        used = []
        scratch.reset()
        thread.clock.keepAnchored()
        if let time = LoomClockTime.layer(layer, origin: thread.clock.origin) {
            for animation in layer.committedAnimations {
                collect(animation, time, geometry, model, &channels)
                channels.settle(scratch)
            }
        }
        for driver in drivers where !used.contains(where: { $0 === driver }) { driver.stop() }
        drivers = used
        let changed = previous.count != used.count || !zip(previous, used).allSatisfy { $0 === $1 }
        let visual = backing.visual
        let opacity = channels.opacity
        opacityText = show(visual, "Opacity", opacity.animated ? opacity.text : nil, opacityText, changed) {
            visual.opacity = layer.opacity
        }
        let (x, y, z) = (channels.x, channels.y, channels.z)
        let offset = x.animated || y.animated || z.animated ? scratch.fit([(x.text, .scalar), (y.text, .scalar), (z.text, .scalar)]) { "Vector3(\($0[0]), \($0[1]), \($0[2]))" } : nil
        offsetText = show(visual, "Offset", offset, offsetText, changed) {
            visual.offset = Vector3(x: Float(geometry.position.x), y: Float(geometry.position.y), z: Float(geometry.zPosition))
        }
        let box = channels.bounds
        let anchor = channels.anchor
        let sublayer = channels.sublayer
        let resized = box[2].animated || box[3].animated
        let anchored = anchor[0].animated || anchor[1].animated
        reshapes = box.contains(where: \.animated) || anchored || anchor[2].animated || sublayer.animated
        let size = resized ? scratch.fit([(box[2].text, .scalar), (box[3].text, .scalar)]) { "Vector2(\($0[0]), \($0[1]))" } : nil
        sizeText = show(visual, "Size", size, sizeText, changed) {
            visual.size = Vector2(x: Float(bounds.size.width), y: Float(bounds.size.height))
        }
        let point = anchored ? scratch.fit([(anchor[0].text, .scalar), (anchor[1].text, .scalar)]) { "Vector2(\($0[0]), \($0[1]))" } : nil
        anchorText = show(visual, "AnchorPoint", point, anchorText, changed) {
            visual.anchorPoint = Vector2(x: Float(geometry.anchorPoint.x), y: Float(geometry.anchorPoint.y))
        }
        let turned = !geometry.transform.isIdentity || geometry.anchorPointZ != 0
        let shaped = channels.transform.animated || anchor[2].animated
            || resized && (turned || geometry.isGeometryFlipped) || anchored && turned
        let matrix = channels.transform.animated ? channels.transform.text : LoomMatrixText.literal(geometry.transform)
        let shape = [(box[2].text, LoomExpressionKind.scalar), (box[3].text, .scalar), (anchor[0].text, .scalar), (anchor[1].text, .scalar), (anchor[2].text, .scalar)]
        let own = shaped ? scratch.fit([(matrix, .matrix)] + shape) { Self.own(geometry.isGeometryFlipped, $0[0], Array($0[1...])) } : nil
        transformText = show(visual, "TransformMatrix", own, transformText, changed) {
            visual.transformMatrix = LoomVisualBacking.matrix(LoomVisualBacking.ownTransform(geometry))
        }
        if let container = backing.sublayerContainer {
            let space = LoomVisualBacking.sublayerSpace(geometry)
            let moved = box[0].animated || box[1].animated
            let transformed = sublayer.animated || !geometry.sublayerTransform.isIdentity && (moved || resized || anchored || anchor[2].animated)
            let inner = sublayer.animated ? sublayer.text : LoomMatrixText.literal(geometry.sublayerTransform)
            var origin: String?
            if transformed {
                origin = scratch.fit([(box[0].text, .scalar), (box[1].text, .scalar), (inner, .matrix)] + shape) { Self.space($0[0], $0[1], $0[2], Array($0[3...])) }
            } else if moved {
                origin = scratch.fit([(box[0].text, .scalar), (box[1].text, .scalar)]) { Self.shift($0[0], $0[1]) }
            }
            originText = show(container, "TransformMatrix", origin, originText, changed) {
                container.transformMatrix = LoomVisualBacking.matrix(space)
            }
        }
        if let brush = backing.background {
            let color = channels.color.flatMap { c in
                c.contains(where: \.animated) ? scratch.fit(c.map { ($0.text, .scalar) }) { "ColorRGB(\(Self.byte($0[3])), \(Self.byte($0[0])), \(Self.byte($0[1])), \(Self.byte($0[2])))" } : nil
            }
            colorText = show(brush, "Color", color, colorText, changed) {
                if let value = layer.backgroundColor.flatMap(LoomVisualBacking.color) { brush.color = value }
            }
        } else {
            colorText = nil
        }
        outline(layer, channels, resized, changed)
    }

    private func outline(_ layer: LoomCoreLayer, _ channels: Channels, _ resized: Bool, _ changed: Bool) {
        let fresh = backing.outlineObjects != outlineObjects
        outlineObjects = backing.outlineObjects
        let box = channels.bounds, radius = channels.radius, border = channels.border
        let parts: [(String, LoomExpressionKind)] = [(box[2].text, .scalar), (box[3].text, .scalar), (radius.text, .scalar), (border.text, .scalar)]
        var wanted: [(key: String, target: CompositionObject, property: String, text: String)] = []
        func want(_ key: String, _ target: CompositionObject, _ property: String, _ build: @escaping ([String]) -> String) {
            wanted.append((key, target, property, scratch.fit(parts) { build(Self.clamped($0)) }))
        }
        if radius.animated || resized {
            for (name, clip) in [("f", backing.fillClip), ("m", backing.maskClip)] {
                if let geometry = clip?.geometry {
                    want("\(name).Size", geometry, "Size") { "Vector2(\($0[0]), \($0[1]))" }
                    want("\(name).CornerRadius", geometry, "CornerRadius") { "Vector2(\($0[2]), \($0[2]))" }
                } else if resized, let rectangle = clip?.rectangle {
                    want("\(name).Right", rectangle, "Right") { $0[0] }
                    want("\(name).Bottom", rectangle, "Bottom") { $0[1] }
                }
            }
        }
        if radius.animated || border.animated || resized, let stroke = backing.stroke, let geometry = backing.edgeGeometry {
            want("e.StrokeThickness", stroke, "StrokeThickness") { $0[3] }
            want("e.Offset", geometry, "Offset") { "Vector2(\($0[3]) / 2, \($0[3]) / 2)" }
            want("e.Size", geometry, "Size") { "Vector2(\($0[0]) - \($0[3]), \($0[1]) - \($0[3]))" }
            if !backing.maskedCorners.isEmpty, radius.animated || layer.cornerRadius > 0 {
                want("e.CornerRadius", geometry, "CornerRadius") { v in
                    let r = "Max(\(v[2]) - \(v[3]) / 2, 0)"
                    return "Vector2(\(r), \(r))"
                }
            }
        }
        if let brush = backing.edgeColor, let c = channels.borderColor, c.contains(where: \.animated) {
            wanted.append(("e.Color", brush, "Color", scratch.fit(c.map { ($0.text, .scalar) }) { "ColorRGB(\(Self.byte($0[3])), \(Self.byte($0[0])), \(Self.byte($0[1])), \(Self.byte($0[2])))" }))
        }
        if let shade = backing.shade {
            let opacity = channels.shadowOpacity, offset = channels.shadowOffset, blur = channels.shadowRadius
            if let c = channels.shadowColor, opacity.animated || c.contains(where: \.animated) {
                let inputs: [(String, LoomExpressionKind)] = c.map { ($0.text, .scalar) } + [(opacity.text, .scalar)]
                wanted.append(("s.Color", shade.shadow, "Color", scratch.fit(inputs) {
                    "ColorRGB(\(Self.byte("(\($0[3]) * Clamp(\($0[4]), 0, 1))")), \(Self.byte($0[0])), \(Self.byte($0[1])), \(Self.byte($0[2])))"
                }))
            }
            if blur.animated {
                wanted.append(("s.BlurRadius", shade.shadow, "BlurRadius", scratch.fit([(blur.text, .scalar)]) { "(Max(\($0[0]), 0) * 3)" }))
            }
            if offset.contains(where: \.animated) {
                wanted.append(("s.Offset", shade.shadow, "Offset", scratch.fit(offset.map { ($0.text, .scalar) }) { "Vector3(\($0[0]), \($0[1]), 0)" }))
            }
            if resized {
                let m = shade.margins
                let (dx, dy) = (LoomClockTime.number(Double(m.left + m.right)), LoomClockTime.number(Double(m.top + m.bottom)))
                wanted.append(("s.SourceSize", shade.surface, "SourceSize", scratch.fit([(box[2].text, .scalar), (box[3].text, .scalar)]) { "Vector2(\($0[0]) + \(dx), \($0[1]) + \(dy))" }))
            }
        }
        if let veil = backing.veil {
            if channels.blur.animated, veil.kind.blurs, let brush = veil.brush {
                let (k, limit) = (LoomClockTime.number(Double(veil.scale)), LoomClockTime.number(Double(LoomVeil.blurLimit)))
                wanted.append(("v.Blur", brush, "Blur.BlurAmount", scratch.fit([(channels.blur.text, .scalar)]) { "(Clamp(\($0[0]), 0, \(limit)) * \(k))" }))
            }
            if resized, !veil.surfaces.isEmpty {
                let m = veil.spill
                let (dx, dy) = (LoomClockTime.number(Double(m.left + m.right)), LoomClockTime.number(Double(m.top + m.bottom)))
                let source = scratch.fit([(box[2].text, .scalar), (box[3].text, .scalar)]) { "Vector2(\($0[0]) + \(dx), \($0[1]) + \(dy))" }
                for (index, surface) in veil.surfaces.enumerated() { wanted.append(("v.SourceSize\(index)", surface, "SourceSize", source)) }
                if let holder = veil.holder { wanted.append(("v.Size", holder, "Size", scratch.fit([(box[2].text, .scalar), (box[3].text, .scalar)]) { "Vector2(\($0[0]), \($0[1]))" })) }
            }
        }
        if let shape = channels.shape, let drawn = backing.drawn {
            func scalar(_ key: String, _ channel: LoomAnimatedChannel, _ target: CompositionObject, _ property: String, _ build: @escaping (String) -> String) {
                guard channel.animated else { return }
                wanted.append((key, target, property, scratch.fit([(channel.text, .scalar)]) { build($0[0]) }))
            }
            scalar("p.TrimStart", shape.strokeStart, drawn.strokeGeometry, "TrimStart") { "Clamp(\($0), 0, 1)" }
            scalar("p.TrimEnd", shape.strokeEnd, drawn.strokeGeometry, "TrimEnd") { "Clamp(\($0), 0, 1)" }
            scalar("p.StrokeThickness", shape.lineWidth, drawn.stroke, "StrokeThickness") { "Max(\($0), 0)" }
            scalar("p.StrokeMiterLimit", shape.miterLimit, drawn.stroke, "StrokeMiterLimit") { "Max(\($0), 1)" }
            scalar("p.StrokeDashOffset", shape.dashPhase, drawn.stroke, "StrokeDashOffset") { $0 }
            for (key, brush, color) in [("p.Fill", drawn.fillBrush, shape.fill), ("p.Stroke", drawn.strokeBrush, shape.stroke)] {
                guard let brush, let c = color, c.contains(where: \.animated) else { continue }
                wanted.append((key, brush, "Color", scratch.fit(c.map { ($0.text, .scalar) }) { "ColorRGB(\(Self.byte($0[3])), \(Self.byte($0[0])), \(Self.byte($0[1])), \(Self.byte($0[2])))" }))
            }
        }
        if let gradient = channels.gradient {
            let start = gradient.start, end = gradient.end
            let points: [(String, LoomExpressionKind)] = (start + end).map { ($0.text, .scalar) }
            let moves = (start + end).contains(where: \.animated)
            if moves, let linear = backing.linearBrush {
                wanted.append(("g.StartPoint", linear, "StartPoint", scratch.fit(points) { "Vector2(\($0[0]), \($0[1]))" }))
                wanted.append(("g.EndPoint", linear, "EndPoint", scratch.fit(points) { "Vector2(\($0[2]), \($0[3]))" }))
            } else if moves, let radial = backing.radialBrush {
                wanted.append(("g.EllipseCenter", radial, "EllipseCenter", scratch.fit(points) { "Vector2(\($0[0]), \($0[1]))" }))
                wanted.append(("g.EllipseRadius", radial, "EllipseRadius", scratch.fit(points) { "Vector2(Abs(\($0[2]) - \($0[0])), Abs(\($0[3]) - \($0[1])))" }))
            } else if moves, let wheel = backing.wheel {
                let half = LoomClockTime.number(Double(backing.wheelSpan / 2))
                wanted.append(("g.RotationAngle", wheel, "RotationAngle", scratch.fit(points) { v in
                    let dx = "(\(v[2]) - \(v[0]))", dy = "(\(v[3]) - \(v[1]))"
                    return "(ACos(\(dx) / Max(Sqrt(\(dx) * \(dx) + \(dy) * \(dy)), 0.000001)) * (\(dy) < 0 ? -1 : 1))"
                }))
                wanted.append(("g.Offset", wheel, "Offset", scratch.fit(points) { "Vector3(\($0[0]) - \(half), \($0[1]) - \(half), 0)" }))
            }
            for (index, stop) in backing.gradeStops.enumerated() where index < gradient.colors.count {
                let c = gradient.colors[index]
                if c.contains(where: \.animated) {
                    wanted.append(("g.Color\(index)", stop, "Color", scratch.fit(c.map { ($0.text, .scalar) }) { "ColorRGB(\(Self.byte($0[3])), \(Self.byte($0[0])), \(Self.byte($0[1])), \(Self.byte($0[2])))" }))
                }
                let offset = gradient.locations[index]
                if offset.animated {
                    wanted.append(("g.Offset\(index)", stop, "Offset", scratch.fit([(offset.text, .scalar)]) { $0[0] }))
                }
            }
        }
        var texts: [String: String] = [:]
        var targets: [String: (target: CompositionObject, property: String)] = [:]
        var restore = false
        for entry in wanted {
            texts[entry.key] = show(entry.target, entry.property, entry.text, lookTexts[entry.key], changed || fresh) {}
            targets[entry.key] = (entry.target, entry.property)
        }
        for (key, old) in lookTargets where texts[key] == nil {
            try! old.target.stopAnimation(old.property)
            restore = true
        }
        lookTexts = texts
        lookTargets = targets
        if restore { backing.reshape(layer) }
    }

    private static func clamped(_ v: [String]) -> [String] {
        let half = "(Min(\(v[0]), \(v[1])) / 2)"
        return [v[0], v[1], "Min(Max(\(v[2]), 0), \(half))", "Min(Max(\(v[3]), 0), \(half))"]
    }

    private static func own(_ flipped: Bool, _ matrix: String, _ shape: [String]) -> String {
        let (width, height, x, y, z) = (shape[0], shape[1], shape[2], shape[3], shape[4])
        let before = LoomMatrixText.translation("-(\(x) * \(width))", "-(\(y) * \(height))", "-(\(z))")
        let after = LoomMatrixText.translation("(\(x) * \(width))", "(\(y) * \(height))", "0")
        let placed = "\(before) * \(matrix) * \(after)"
        guard flipped else { return placed }
        return "Matrix4x4(1, 0, 0, 0, 0, -1, 0, 0, 0, 0, 1, 0, 0, \(height), 0, 1) * \(placed)"
    }

    private static func byte(_ channel: String) -> String {
        "(Clamp(\(channel), 0, 1) * 255)"
    }

    private static func shift(_ x: String, _ y: String) -> String {
        LoomMatrixText.translation("-(\(x))", "-(\(y))", "0")
    }

    private static func space(_ x: String, _ y: String, _ matrix: String, _ shape: [String]) -> String {
        let (width, height, ax, ay, az) = (shape[0], shape[1], shape[2], shape[3], shape[4])
        let before = LoomMatrixText.translation("-(\(ax) * \(width))", "-(\(ay) * \(height))", "-(\(az))")
        let after = LoomMatrixText.translation("(\(ax) * \(width))", "(\(ay) * \(height))", az)
        return "\(shift(x, y)) * \(before) * \(matrix) * \(after) * Matrix4x4.CreateScale(Vector3(1, 1, 0))"
    }

    private func show(_ target: CompositionObject, _ property: String, _ text: String?, _ shown: String?, _ changed: Bool, model: () -> Void) -> String? {
        guard let text else {
            if shown != nil {
                try! target.stopAnimation(property)
                model()
            }
            return nil
        }
        guard changed || text != shown else { return text }
        let expression = try! thread.compositor.createExpressionAnimation(text)!
        scratch.bind(expression)
        try! target.startAnimation(property, expression)
        return text
    }

    private func collect(_ animation: LoomAnimation, _ time: LoomClockTime, _ geometry: LoomLayerGeometry, _ color: LoomColorValue?, _ channels: inout Channels) {
        if let group = animation as? LoomAnimationGroup {
            guard let children = group.animations, let inner = time.through(LoomPresented.timing(group)) else { return }
            for child in children { collect(child, inner, geometry, color, &channels) }
            return
        }
        guard let property = animation as? LoomPropertyAnimation, let path = LoomPresented.path(property) else { return }
        if let basic = property as? LoomBasicAnimation, basic.fromValue == nil, basic.toValue == nil, basic.byValue == nil { return }
        switch path {
        case "opacity":
            scalar(property, time, &channels.opacity, component: false)
        case "position":
            guard let leaf = LoomPresented.leaf(property, running: CGPoint(x: 0, y: 0), decode: LoomPresented.point) else { return }
            let values = leaf.model.values.map { [Double($0.x), Double($0.y)] }
            guard let driver = drive(property, leaf.model, values, time) else { return }
            channels.x.apply(driver, leaf, 0, values)
            channels.y.apply(driver, leaf, 1, values)
        case "position.x":
            scalar(property, time, &channels.x, component: true)
        case "position.y":
            scalar(property, time, &channels.y, component: true)
        case "zPosition":
            scalar(property, time, &channels.z, component: false)
        case "bounds":
            guard let leaf = LoomPresented.leaf(property, running: geometry.bounds, decode: LoomPresented.rect) else { return }
            let values = leaf.model.values.map { [Double($0.origin.x), Double($0.origin.y), Double($0.size.width), Double($0.size.height)] }
            guard let driver = drive(property, leaf.model, values, time) else { return }
            for index in 0..<4 { channels.bounds[index].apply(driver, leaf, index, values) }
        case "bounds.origin.x":
            scalar(property, time, &channels.bounds[0], component: true)
        case "bounds.origin.y":
            scalar(property, time, &channels.bounds[1], component: true)
        case "bounds.size.width":
            scalar(property, time, &channels.bounds[2], component: true)
        case "bounds.size.height":
            scalar(property, time, &channels.bounds[3], component: true)
        case "transform":
            transform(property, time, &channels.transform)
        case _ where path.hasPrefix("transform."):
            component(property, String(path.dropFirst("transform.".count)), time, &channels.transform)
        case "sublayerTransform":
            transform(property, time, &channels.sublayer)
        case _ where path.hasPrefix("sublayerTransform."):
            component(property, String(path.dropFirst("sublayerTransform.".count)), time, &channels.sublayer)
        case "anchorPoint":
            guard let leaf = LoomPresented.leaf(property, running: CGPoint(x: 0, y: 0), decode: LoomPresented.point) else { return }
            let values = leaf.model.values.map { [Double($0.x), Double($0.y)] }
            guard let driver = drive(property, leaf.model, values, time) else { return }
            channels.anchor[0].apply(driver, leaf, 0, values)
            channels.anchor[1].apply(driver, leaf, 1, values)
        case "anchorPoint.x":
            scalar(property, time, &channels.anchor[0], component: true)
        case "anchorPoint.y":
            scalar(property, time, &channels.anchor[1], component: true)
        case "anchorPointZ":
            scalar(property, time, &channels.anchor[2], component: false)
        case "backgroundColor":
            guard let color, channels.color != nil,
                  let leaf = LoomPresented.leaf(property, running: color, decode: LoomPresented.color) else { return }
            let values = leaf.model.values.map { [$0.red, $0.green, $0.blue, $0.alpha] }
            guard let driver = drive(property, leaf.model, values, time) else { return }
            for index in 0..<4 { channels.color![index].apply(driver, leaf, index, values) }
        case "shadowOpacity":
            scalar(property, time, &channels.shadowOpacity, component: false)
        case "shadowRadius":
            scalar(property, time, &channels.shadowRadius, component: false)
        case "shadowOffset":
            guard let leaf = LoomPresented.leaf(property, running: CGSize(width: 0, height: 0), decode: LoomPresented.size) else { return }
            let values = leaf.model.values.map { [Double($0.width), Double($0.height)] }
            guard let driver = drive(property, leaf.model, values, time) else { return }
            channels.shadowOffset[0].apply(driver, leaf, 0, values)
            channels.shadowOffset[1].apply(driver, leaf, 1, values)
        case "shadowOffset.width":
            scalar(property, time, &channels.shadowOffset[0], component: true)
        case "shadowOffset.height":
            scalar(property, time, &channels.shadowOffset[1], component: true)
        case "shadowColor":
            guard let model = channels.shadowModel, channels.shadowColor != nil,
                  let leaf = LoomPresented.leaf(property, running: model, decode: LoomPresented.color) else { return }
            let values = leaf.model.values.map { [$0.red, $0.green, $0.blue, $0.alpha] }
            guard let driver = drive(property, leaf.model, values, time) else { return }
            for index in 0..<4 { channels.shadowColor![index].apply(driver, leaf, index, values) }
        case "cornerRadius":
            scalar(property, time, &channels.radius, component: false)
        case LoomCoreLayer.blurPath:
            scalar(property, time, &channels.blur, component: false)
        case "borderWidth":
            scalar(property, time, &channels.border, component: false)
        case "borderColor":
            guard let model = channels.borderModel, channels.borderColor != nil,
                  let leaf = LoomPresented.leaf(property, running: model, decode: LoomPresented.color) else { return }
            let values = leaf.model.values.map { [$0.red, $0.green, $0.blue, $0.alpha] }
            guard let driver = drive(property, leaf.model, values, time) else { return }
            for index in 0..<4 { channels.borderColor![index].apply(driver, leaf, index, values) }
        case "strokeStart", "strokeEnd", "lineWidth", "miterLimit", "lineDashPhase":
            guard channels.shape != nil else { return }
            switch path {
            case "strokeStart": scalar(property, time, &channels.shape!.strokeStart, component: false)
            case "strokeEnd": scalar(property, time, &channels.shape!.strokeEnd, component: false)
            case "lineWidth": scalar(property, time, &channels.shape!.lineWidth, component: false)
            case "miterLimit": scalar(property, time, &channels.shape!.miterLimit, component: false)
            default: scalar(property, time, &channels.shape!.dashPhase, component: false)
            }
        case "fillColor", "strokeColor":
            let fill = path == "fillColor"
            guard let shape = channels.shape, let model = fill ? shape.fillModel : shape.strokeModel, (fill ? shape.fill : shape.stroke) != nil,
                  let leaf = LoomPresented.leaf(property, running: model, decode: LoomPresented.color) else { return }
            let values = leaf.model.values.map { [$0.red, $0.green, $0.blue, $0.alpha] }
            guard let driver = drive(property, leaf.model, values, time) else { return }
            for index in 0..<4 {
                if fill {
                    channels.shape!.fill![index].apply(driver, leaf, index, values)
                } else {
                    channels.shape!.stroke![index].apply(driver, leaf, index, values)
                }
            }
        case "startPoint", "endPoint":
            guard channels.gradient != nil,
                  let leaf = LoomPresented.leaf(property, running: CGPoint(x: 0, y: 0), decode: LoomPresented.point) else { return }
            let values = leaf.model.values.map { [Double($0.x), Double($0.y)] }
            guard let driver = drive(property, leaf.model, values, time) else { return }
            for index in 0..<2 {
                if path == "startPoint" {
                    channels.gradient!.start[index].apply(driver, leaf, index, values)
                } else {
                    channels.gradient!.end[index].apply(driver, leaf, index, values)
                }
            }
        case "colors":
            guard let gradient = channels.gradient,
                  let leaf = LoomPresented.leaf(property, running: gradient.colorModel, decode: LoomCoreGradientLayer.colorValues) else { return }
            let count = gradient.colorModel.count
            guard leaf.model.values.allSatisfy({ $0.count == count }) else { return }
            let values = leaf.model.values.map { $0.flatMap { [$0.red, $0.green, $0.blue, $0.alpha] } }
            guard let driver = drive(property, leaf.model, values, time) else { return }
            for stop in 0..<count {
                for index in 0..<4 { channels.gradient!.colors[stop][index].apply(driver, leaf, stop * 4 + index, values) }
            }
        case "locations":
            guard let gradient = channels.gradient,
                  let leaf = LoomPresented.leaf(property, running: gradient.locationModel, decode: LoomCoreGradientLayer.locationValues) else { return }
            let count = gradient.locationModel.count
            guard leaf.model.values.allSatisfy({ $0.count == count }) else { return }
            guard let driver = drive(property, leaf.model, leaf.model.values, time) else { return }
            for index in 0..<count { channels.gradient!.locations[index].apply(driver, leaf, index, leaf.model.values) }
        default:
            break
        }
    }

    private func transform(_ property: LoomPropertyAnimation, _ time: LoomClockTime, _ channel: inout LoomTransformChannel) {
        guard !channel.failed else { return }
        let running = channel.constant
        guard let leaf = LoomPresented.leaf(property, running: running ?? .identity, decode: LoomPresented.matrix) else { return }
        if running == nil, leaf.runningFrom || leaf.runningTo { return }
        let model = leaf.model
        let keyFrames = property is LoomKeyframeAnimation
        var values: [[Double]] = []
        if keyFrames, !model.discrete {
            guard let flattened = LoomMatrixText.flattened(model.values) else { return }
            values = flattened
        }
        guard let local = time.through(model.timing) else { return }
        let driver = drivers.first { $0.animation === property }
            ?? LoomAnimationDriver(property, model, values, keyFrames: keyFrames, groups: values.isEmpty ? nil : LoomKeyGroup.transform, thread: thread)
        driver.name = "a\(used.count)"
        driver.drive(local.progress(over: model.timing.duration), when: local.condition)
        used.append(driver)
        scratch.track(driver)
        channel.apply(driver.transform(model.values), gate: driver.gate, additive: model.additive)
    }

    private func component(_ property: LoomPropertyAnimation, _ name: String, _ time: LoomClockTime, _ channel: inout LoomTransformChannel) {
        if let basic = property as? LoomBasicAnimation, basic.fromValue == nil || basic.toValue == nil { return }
        guard let leaf = LoomPresented.leaf(property, running: 0.0, decode: LoomPresented.number),
              let driver = drive(property, leaf.model, leaf.model.values.map { [$0] }, time) else { return }
        let values = leaf.model.values.map { [$0] }
        channel.component(name) { part, base in part.apply(driver, leaf, 0, values, base: base) }
    }

    private func scalar(_ property: LoomPropertyAnimation, _ time: LoomClockTime, _ channel: inout LoomAnimatedChannel, component: Bool) {
        if component, let basic = property as? LoomBasicAnimation, basic.fromValue == nil || basic.toValue == nil { return }
        guard let leaf = LoomPresented.leaf(property, running: 0.0, decode: LoomPresented.number) else { return }
        let values = leaf.model.values.map { [$0] }
        guard let driver = drive(property, leaf.model, values, time) else { return }
        channel.apply(driver, leaf, 0, values)
    }

    private func drive<V>(_ animation: LoomPropertyAnimation, _ model: LoomAnimationModel<V>, _ values: [[Double]], _ time: LoomClockTime) -> LoomAnimationDriver? {
        guard let local = time.through(model.timing) else { return nil }
        let driver = drivers.first { $0.animation === animation }
            ?? LoomAnimationDriver(animation, model, values, keyFrames: animation is LoomKeyframeAnimation, thread: thread)
        driver.name = "a\(used.count)"
        driver.drive(local.progress(over: model.timing.duration), when: local.condition)
        used.append(driver)
        scratch.track(driver)
        return driver
    }
}

struct LoomAnimatedChannel {
    private(set) var text: String
    private(set) var animated = false

    init(_ model: Double) {
        text = LoomClockTime.number(model)
    }

    mutating func settle(_ scratch: LoomExpressionScratch) {
        text = scratch.settle(text, as: .scalar)
    }

    mutating func apply<V>(_ driver: LoomAnimationDriver, _ leaf: LoomPresented.Leaf<V>, _ component: Int, _ values: [[Double]], base: String? = nil) {
        let from = leaf.runningFrom ? text : LoomClockTime.number(values[0][component])
        let to = leaf.runningTo ? text : LoomClockTime.number(values[values.count - 1][component])
        let value = driver.value(component, from: from, to: to)
        let next = leaf.model.additive ? "(\(base ?? text) + \(value))" : value
        text = driver.gate.map { "(\($0) ? \(next) : \(text))" } ?? next
        animated = true
    }
}

struct LoomKeyGroup {
    let name: String
    let range: Range<Int>
    let rotation: Bool

    static func whole(_ width: Int) -> [LoomKeyGroup] {
        stride(from: 0, to: max(width, 1), by: 4).map { LoomKeyGroup(name: $0 == 0 ? "v" : "v\($0 / 4)", range: $0..<min($0 + 4, width), rotation: false) }
    }

    static let transform = [
        LoomKeyGroup(name: "gt", range: 0..<3, rotation: false),
        LoomKeyGroup(name: "gs", range: 3..<6, rotation: false),
        LoomKeyGroup(name: "gk", range: 6..<9, rotation: false),
        LoomKeyGroup(name: "gw", range: 9..<13, rotation: false),
        LoomKeyGroup(name: "gr", range: 13..<17, rotation: true),
    ]
}

final class LoomAnimationDriver {
    let animation: LoomAnimation
    let properties: CompositionPropertySet
    var name = ""
    private var condition: String?
    private let thread: LoomCompositionThread
    private let shape: Shape
    private let width: Int
    private let values: [[Double]]
    private let groups: [LoomKeyGroup]
    private let keyTimes: [Double]?
    private let duration: Double
    private let eased: Bool
    private var progress: String?
    private var ends: [LoomTransform3D]?
    private var animated: Set<String> = []
    private static let span = 3600.0

    private enum Shape {
        case linear
        case curve
        case spring(LoomSpringCurve)
        case keyFrames
        case discrete
    }

    init<V>(_ animation: LoomPropertyAnimation, _ model: LoomAnimationModel<V>, _ values: [[Double]], keyFrames: Bool, groups: [LoomKeyGroup]? = nil, thread: LoomCompositionThread) {
        self.animation = animation
        self.thread = thread
        self.values = values
        width = values.first?.count ?? 1
        self.groups = groups ?? LoomKeyGroup.whole(width)
        duration = model.timing.duration
        keyTimes = model.keyTimes?.count == model.values.count ? model.keyTimes : nil
        eased = model.overall.map { !$0.isLinear } ?? false
        if model.discrete {
            shape = .discrete
        } else if keyFrames {
            shape = .keyFrames
        } else if case let .spring(spring) = model.curves.first {
            shape = .spring(spring)
        } else if case let .timing(function) = model.curves.first, !function.isLinear {
            shape = .curve
        } else {
            shape = .linear
        }
        let compositor = thread.compositor
        let set = try! compositor.createPropertySet()!
        try! set.insertScalar("p", 0)
        try! set.insertScalar("on", 1)
        properties = set
        if let overall = model.overall, eased {
            try! set.insertScalar("o", 0)
            let frames = try! compositor.createScalarKeyFrameAnimation()!
            try! frames.insertKeyFrame(0, 0, Self.easing(.linear, compositor))
            try! frames.insertKeyFrame(1, 1, Self.easing(overall, compositor))
            start("o", frames)
        }
        switch shape {
        case .curve:
            guard case let .timing(function) = model.curves.first else { break }
            try! set.insertScalar("q", 0)
            let frames = try! compositor.createScalarKeyFrameAnimation()!
            try! frames.insertKeyFrame(0, 0, Self.easing(.linear, compositor))
            try! frames.insertKeyFrame(1, 1, Self.easing(function, compositor))
            start("q", frames)
        case .keyFrames:
            guard !values.isEmpty else { break }
            let times = keyTimes ?? values.indices.map { values.count > 1 ? Double($0) / Double(values.count - 1) : 0 }
            func curve(_ index: Int) -> LoomTimingFunction {
                guard !model.curves.isEmpty, case let .timing(function) = model.curves[min(index, model.curves.count - 1)] else { return .linear }
                return function
            }
            func frames<K>(_ create: () -> K, _ insert: (K, Float, [Double], CompositionEasingFunction) -> Void, _ range: Range<Int>) -> K {
                let animation = create()
                if times[0] > 0 { insert(animation, 0, Array(values[0][range]), Self.easing(.linear, compositor)) }
                for index in values.indices {
                    insert(animation, Float(times[index]), Array(values[index][range]), Self.easing(index == 0 ? .linear : curve(index - 1), compositor))
                }
                return animation
            }
            for group in self.groups {
                let first = Array(values[0][group.range])
                let animation: KeyFrameAnimation
                if group.rotation {
                    try! set.insertQuaternion(group.name, Self.quaternion(first))
                    animation = frames({ try! compositor.createQuaternionKeyFrameAnimation()! }, { try! $0.insertKeyFrame($1, Self.quaternion($2), $3) }, group.range)
                } else {
                    switch group.range.count {
                    case 1:
                        try! set.insertScalar(group.name, Float(first[0]))
                        animation = frames({ try! compositor.createScalarKeyFrameAnimation()! }, { try! $0.insertKeyFrame($1, Float($2[0]), $3) }, group.range)
                    case 2:
                        try! set.insertVector2(group.name, Self.vector2(first))
                        animation = frames({ try! compositor.createVector2KeyFrameAnimation()! }, { try! $0.insertKeyFrame($1, Self.vector2($2), $3) }, group.range)
                    case 3:
                        try! set.insertVector3(group.name, Self.vector3(first))
                        animation = frames({ try! compositor.createVector3KeyFrameAnimation()! }, { try! $0.insertKeyFrame($1, Self.vector3($2), $3) }, group.range)
                    default:
                        try! set.insertVector4(group.name, Self.vector4(first))
                        animation = frames({ try! compositor.createVector4KeyFrameAnimation()! }, { try! $0.insertKeyFrame($1, Self.vector4($2), $3) }, group.range)
                    }
                }
                start(group.name, animation)
            }
        case .linear, .spring, .discrete:
            break
        }
    }

    private func start(_ property: String, _ frames: KeyFrameAnimation) {
        frames.duration = TimeSpan(duration: Int64(Self.span * 10_000_000))
        try! properties.startAnimation(property, frames)
        animated.insert(property)
    }

    private static func vector2(_ v: [Double]) -> Vector2 { Vector2(x: Float(v[0]), y: Float(v[1])) }
    private static func vector3(_ v: [Double]) -> Vector3 { Vector3(x: Float(v[0]), y: Float(v[1]), z: Float(v[2])) }
    private static func vector4(_ v: [Double]) -> Vector4 { Vector4(x: Float(v[0]), y: Float(v[1]), z: Float(v[2]), w: Float(v[3])) }
    private static func quaternion(_ v: [Double]) -> Quaternion { Quaternion(x: Float(v[0]), y: Float(v[1]), z: Float(v[2]), w: Float(v[3])) }

    private static func easing(_ function: LoomTimingFunction, _ compositor: Compositor) -> CompositionEasingFunction {
        if function.isLinear { return try! compositor.createLinearEasingFunction()! }
        return try! compositor.createCubicBezierEasingFunction(
            Vector2(x: Float(function.x1), y: Float(function.y1)),
            Vector2(x: Float(function.x2), y: Float(function.y2))
        )!
    }

    var gate: String? {
        condition == nil ? nil : "(\(name).on > 0)"
    }

    func drive(_ progress: String, when condition: String?) {
        if progress != self.progress {
            self.progress = progress
            compute("p", progress)
            if eased { steer("o", progress) }
            switch shape {
            case .curve: steer("q", eased ? "s.o" : progress)
            case .keyFrames: for group in groups where !values.isEmpty { steer(group.name, eased ? "s.o" : progress) }
            default: break
            }
        }
        guard condition != self.condition else { return }
        self.condition = condition
        if let condition {
            compute("on", "((\(condition)) ? 1 : 0)")
        } else {
            try! properties.stopAnimation("on")
            animated.remove("on")
            try! properties.insertScalar("on", 1)
        }
    }

    private func compute(_ property: String, _ text: String, as kind: LoomExpressionKind = .scalar) {
        if !animated.contains(property) { kind.insert(property, into: properties) }
        start(property, text)
    }

    private func start(_ property: String, _ text: String) {
        let expression = try! thread.compositor.createExpressionAnimation(text)!
        try! expression.setReferenceParameter("clock", thread.clock.properties)
        try! expression.setReferenceParameter("s", properties)
        try! properties.startAnimation(property, expression)
        animated.insert(property)
    }

    private func steer(_ property: String, _ progress: String) {
        let controller = try! properties.tryGetAnimationController(property)!
        try! controller.pause()
        let expression = try! thread.compositor.createExpressionAnimation(progress)!
        try! expression.setReferenceParameter("clock", thread.clock.properties)
        if eased { try! expression.setReferenceParameter("s", properties) }
        try! controller.startAnimation("Progress", expression)
    }

    private var fraction: String {
        let p = eased ? "s.o" : "s.p"
        switch shape {
        case .curve: return "s.q"
        case let .spring(spring): return Self.spring(spring, "(\(p) * \(LoomClockTime.number(duration)))")
        default: return p
        }
    }

    func value(_ component: Int, from: String, to: String) -> String {
        let p = eased ? "\(name).o" : "\(name).p"
        switch shape {
        case .linear:
            return Self.blend(from, to, p)
        case .curve:
            return Self.blend(from, to, "\(name).q")
        case let .spring(spring):
            return Self.blend(from, to, Self.spring(spring, "(\(p) * \(LoomClockTime.number(duration)))"))
        case .keyFrames:
            let group = component / 4
            let key = group == 0 ? "v" : "v\(group)"
            return min(width - group * 4, 4) == 1 ? "\(name).\(key)" : "\(name).\(key).\(["X", "Y", "Z", "W"][component % 4])"
        case .discrete:
            return discrete(eased ? "\(name).o" : "\(name).p", values.map { LoomClockTime.number($0[component]) })
        }
    }

    func transform(_ ends: [LoomTransform3D]) -> String {
        if ends != self.ends {
            self.ends = ends
            compute("m", matrix(ends), as: .matrix)
        }
        return "\(name).m"
    }

    private func matrix(_ ends: [LoomTransform3D]) -> String {
        switch shape {
        case .keyFrames:
            let skewed = values.contains { $0[6..<9].contains { $0 != 0 } }
            let projected = values.contains { Array($0[9..<13]) != [0, 0, 0, 1] }
            return LoomMatrixText.compose(
                translation: "s.gt", scale: "s.gs",
                skew: skewed ? ["s.gk.X", "s.gk.Y", "s.gk.Z"] : nil,
                perspective: projected ? ["s.gw.X", "s.gw.Y", "s.gw.Z", "s.gw.W"] : nil,
                rotation: "s.gr")
        case .discrete:
            for (index, end) in ends.enumerated() { try! properties.insertMatrix4x4("k\(index)", LoomVisualBacking.matrix(end)) }
            return discrete(eased ? "s.o" : "s.p", ends.indices.map { "s.k\($0)" })
        default:
            compute("f", fraction)
            guard ends.count == 2, let a = LoomDecomposedTransform(ends[0]), let b = LoomDecomposedTransform(ends[1]) else {
                return "((s.f < 0.5) ? \(LoomMatrixText.literal(ends[0])) : \(LoomMatrixText.literal(ends[ends.count - 1])))"
            }
            func blend(_ x: Double, _ y: Double) -> String {
                x == y ? LoomClockTime.number(x) : Self.blend(LoomClockTime.number(x), LoomClockTime.number(y), "s.f")
            }
            func part(_ name: String, _ kind: LoomExpressionKind, _ x: [Double], _ y: [Double]) -> String {
                compute(name, "\(kind.type)(\(zip(x, y).map(blend).joined(separator: ", ")))", as: kind)
                return "s.\(name)"
            }
            let skewed = a.skew != .zero || b.skew != .zero
            let projected = a.perspective != SIMD4(0, 0, 0, 1) || b.perspective != SIMD4(0, 0, 0, 1)
            let translation = part("mt", .vector3, [a.translation.x, a.translation.y, a.translation.z], [b.translation.x, b.translation.y, b.translation.z])
            let scale = part("ms", .vector3, [a.scale.x, a.scale.y, a.scale.z], [b.scale.x, b.scale.y, b.scale.z])
            let skew = skewed ? part("mk", .vector3, [a.skew.x, a.skew.y, a.skew.z], [b.skew.x, b.skew.y, b.skew.z]) : nil
            let perspective = projected ? part("mw", .vector4, (0..<4).map { a.perspective[$0] }, (0..<4).map { b.perspective[$0] }) : nil
            compute("mq", slerp(a.quaternion, b.quaternion), as: .quaternion)
            return LoomMatrixText.compose(
                translation: translation,
                scale: scale,
                skew: skew.map { s in ["X", "Y", "Z"].map { "\(s).\($0)" } },
                perspective: perspective.map { p in ["X", "Y", "Z", "W"].map { "\(p).\($0)" } },
                rotation: "s.mq")
        }
    }

    private func slerp(_ from: SIMD4<Double>, _ to: SIMD4<Double>) -> String {
        var target = to
        var product = (from * target).sum()
        if product < 0 {
            target = -target
            product = -product
        }
        product = min(product, 1)
        guard product < 1 else { return LoomMatrixText.quaternion(from.x, from.y, from.z, from.w) }
        let theta = LoomClockTime.number(acos(product))
        let root = (1 - product * product).squareRoot()
        compute("qa", "(Cos(s.f * \(theta)) - \(LoomClockTime.number(product / root)) * Sin(s.f * \(theta)))")
        compute("qb", "(Sin(s.f * \(theta)) * \(LoomClockTime.number(1 / root)))")
        let parts = (0..<4).map { "(\(LoomClockTime.number(from[$0])) * s.qa + \(LoomClockTime.number(target[$0])) * s.qb)" }
        return "Quaternion(\(parts.joined(separator: ", ")))"
    }

    private static func blend(_ from: String, _ to: String, _ progress: String) -> String {
        "(\(from) + (\(to) - \(from)) * \(progress))"
    }

    private func discrete(_ p: String, _ texts: [String]) -> String {
        let n = texts.count
        var text = texts[n - 1]
        for index in stride(from: n - 2, through: 0, by: -1) {
            let bound = keyTimes.map { $0[index + 1] } ?? Double(index + 1) / Double(n)
            text = "((\(p) >= \(LoomClockTime.number(bound))) ? \(text) : \(texts[index]))"
        }
        return text
    }

    private static func spring(_ spring: LoomSpringCurve, _ t: String) -> String {
        guard spring.mass > 0, spring.stiffness > 0 else { return "1" }
        let w0 = (spring.stiffness / spring.mass).squareRoot()
        let zeta = spring.damping / (2 * (spring.stiffness * spring.mass).squareRoot())
        let e = "2.718281828459045"
        if zeta < 1 {
            let wd = w0 * (1 - zeta * zeta).squareRoot()
            let c = (zeta * w0 - spring.initialVelocity) / wd
            return "(1 - Pow(\(e), \(LoomClockTime.number(-zeta * w0)) * \(t)) * (Cos(\(LoomClockTime.number(wd)) * \(t)) + \(LoomClockTime.number(c)) * Sin(\(LoomClockTime.number(wd)) * \(t))))"
        }
        return "(1 - Pow(\(e), \(LoomClockTime.number(-w0)) * \(t)) * (1 + \(LoomClockTime.number(w0 - spring.initialVelocity)) * \(t)))"
    }

    func stop() {
        for property in animated { try! properties.stopAnimation(property) }
        animated = []
    }
}
