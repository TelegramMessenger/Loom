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
    private var reshapes = false

    private struct Channels {
        var opacity: LoomAnimatedChannel
        var x: LoomAnimatedChannel
        var y: LoomAnimatedChannel
        var z: LoomAnimatedChannel
        var bounds: [LoomAnimatedChannel]
        var color: [LoomAnimatedChannel]?
    }

    init(backing: LoomVisualBacking, thread: LoomCompositionThread) {
        self.backing = backing
        self.thread = thread
    }

    var isIdle: Bool { drivers.isEmpty && !reshapes && opacityText == nil && offsetText == nil && sizeText == nil && originText == nil && colorText == nil }

    func update(_ layer: LoomCoreLayer, _ changes: LoomLayerChanges) {
        guard changes.contains(.animations) || changes.contains(.timing)
            || changes.contains(.opacity) && opacityText != nil
            || changes.contains(.geometry) && (offsetText != nil || sizeText != nil || originText != nil)
            || changes.contains(.sublayers) && reshapes
            || changes.contains(.look) && colorText != nil else { return }
        rebuild(layer)
    }

    func rebuild(_ layer: LoomCoreLayer) {
        let geometry = layer.layerGeometry
        let bounds = geometry.bounds
        let model = layer.backgroundColor.flatMap(LoomPresented.color)
        var channels = Channels(
            opacity: LoomAnimatedChannel(Double(layer.opacity)),
            x: LoomAnimatedChannel(Double(geometry.position.x)),
            y: LoomAnimatedChannel(Double(geometry.position.y)),
            z: LoomAnimatedChannel(Double(geometry.zPosition)),
            bounds: [bounds.origin.x, bounds.origin.y, bounds.size.width, bounds.size.height].map { LoomAnimatedChannel(Double($0)) },
            color: model.map { [$0.red, $0.green, $0.blue, $0.alpha].map(LoomAnimatedChannel.init) }
        )
        let previous = used
        used = []
        thread.clock.keepAnchored()
        if let time = LoomClockTime.layer(layer, origin: thread.clock.origin) {
            for animation in layer.committedAnimations {
                collect(animation, time, geometry, model, &channels)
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
        let offset = x.animated || y.animated || z.animated ? "Vector3(\(x.text), \(y.text), \(z.text))" : nil
        offsetText = show(visual, "Offset", offset, offsetText, changed) {
            visual.offset = Vector3(x: Float(geometry.position.x), y: Float(geometry.position.y), z: Float(geometry.zPosition))
        }
        let box = channels.bounds
        reshapes = box.contains(where: \.animated)
        let size = box[2].animated || box[3].animated ? "Vector2(\(box[2].text), \(box[3].text))" : nil
        sizeText = show(visual, "Size", size, sizeText, changed) {
            visual.size = Vector2(x: Float(bounds.size.width), y: Float(bounds.size.height))
        }
        if let container = backing.sublayerContainer {
            let space = LoomVisualBacking.sublayerSpace(geometry)
            let origin = box[0].animated || box[1].animated ? Self.space(geometry, box[0].text, box[1].text) : nil
            originText = show(container, "TransformMatrix", origin, originText, changed) {
                container.transformMatrix = LoomVisualBacking.matrix(space)
            }
        }
        if let brush = backing.background {
            let color = channels.color.flatMap { c in c.contains(where: \.animated) ? "ColorRGB(\(Self.byte(c[3].text)), \(Self.byte(c[0].text)), \(Self.byte(c[1].text)), \(Self.byte(c[2].text)))" : nil }
            colorText = show(brush, "Color", color, colorText, changed) {
                if let value = layer.backgroundColor.flatMap(LoomVisualBacking.color) { brush.color = value }
            }
        } else {
            colorText = nil
        }
    }

    private static func byte(_ channel: String) -> String {
        "(Clamp(\(channel), 0, 1) * 255)"
    }

    private static func space(_ geometry: LoomLayerGeometry, _ x: String, _ y: String) -> String {
        let translation = "Matrix4x4.CreateTranslation(Vector3(-\(x), -\(y), 0))"
        guard var m = geometry.sublayerMatrix else { return translation }
        m.m13 = 0
        m.m23 = 0
        m.m33 = 0
        m.m43 = 0
        let entries = [m.m11, m.m12, m.m13, m.m14, m.m21, m.m22, m.m23, m.m24, m.m31, m.m32, m.m33, m.m34, m.m41, m.m42, m.m43, m.m44]
        return "\(translation) * Matrix4x4(\(entries.map { LoomClockTime.number(Double($0)) }.joined(separator: ", ")))"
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
        try! expression.setReferenceParameter("clock", thread.clock.properties)
        for driver in used {
            try! expression.setReferenceParameter(driver.name, driver.properties)
        }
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
        case "backgroundColor":
            guard let color, channels.color != nil,
                  let leaf = LoomPresented.leaf(property, running: color, decode: LoomPresented.color) else { return }
            let values = leaf.model.values.map { [$0.red, $0.green, $0.blue, $0.alpha] }
            guard let driver = drive(property, leaf.model, values, time) else { return }
            for index in 0..<4 { channels.color![index].apply(driver, leaf, index, values) }
        default:
            break
        }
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
        return driver
    }
}

struct LoomAnimatedChannel {
    private(set) var text: String
    private(set) var animated = false

    init(_ model: Double) {
        text = LoomClockTime.number(model)
    }

    mutating func apply<V>(_ driver: LoomAnimationDriver, _ leaf: LoomPresented.Leaf<V>, _ component: Int, _ values: [[Double]]) {
        let from = leaf.runningFrom ? text : LoomClockTime.number(values[0][component])
        let to = leaf.runningTo ? text : LoomClockTime.number(values[values.count - 1][component])
        let value = driver.value(component, from: from, to: to)
        let next = leaf.model.additive ? "(\(text) + \(value))" : value
        text = driver.gate.map { "(\($0) ? \(next) : \(text))" } ?? next
        animated = true
    }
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
    private let keyTimes: [Double]?
    private let duration: Double
    private let eased: Bool
    private var progress: String?
    private static let span = 3600.0

    private enum Shape {
        case linear
        case curve
        case spring(LoomSpringCurve)
        case keyFrames
        case discrete
    }

    init<V>(_ animation: LoomPropertyAnimation, _ model: LoomAnimationModel<V>, _ values: [[Double]], keyFrames: Bool, thread: LoomCompositionThread) {
        self.animation = animation
        self.thread = thread
        self.values = values
        width = values.first?.count ?? 1
        duration = model.timing.duration
        keyTimes = model.keyTimes?.count == values.count ? model.keyTimes : nil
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
            frames.duration = TimeSpan(duration: Int64(Self.span * 10_000_000))
            try! set.startAnimation("o", frames)
        }
        switch shape {
        case .curve:
            guard case let .timing(function) = model.curves.first else { break }
            try! set.insertScalar("q", 0)
            let frames = try! compositor.createScalarKeyFrameAnimation()!
            try! frames.insertKeyFrame(0, 0, Self.easing(.linear, compositor))
            try! frames.insertKeyFrame(1, 1, Self.easing(function, compositor))
            frames.duration = TimeSpan(duration: Int64(Self.span * 10_000_000))
            try! set.startAnimation("q", frames)
        case .keyFrames:
            let times = keyTimes ?? values.indices.map { values.count > 1 ? Double($0) / Double(values.count - 1) : 0 }
            func curve(_ index: Int) -> LoomTimingFunction {
                guard !model.curves.isEmpty, case let .timing(function) = model.curves[min(index, model.curves.count - 1)] else { return .linear }
                return function
            }
            func frames<K>(_ create: () -> K, _ insert: (K, Float, [Double], CompositionEasingFunction) -> Void) -> K {
                let animation = create()
                if times[0] > 0 { insert(animation, 0, values[0], Self.easing(.linear, compositor)) }
                for index in values.indices {
                    insert(animation, Float(times[index]), values[index], Self.easing(index == 0 ? .linear : curve(index - 1), compositor))
                }
                return animation
            }
            let animation: KeyFrameAnimation
            switch width {
            case 1:
                try! set.insertScalar("v", Float(values[0][0]))
                animation = frames({ try! compositor.createScalarKeyFrameAnimation()! }) { try! $0.insertKeyFrame($1, Float($2[0]), $3) }
            case 2:
                try! set.insertVector2("v", Self.vector2(values[0]))
                animation = frames({ try! compositor.createVector2KeyFrameAnimation()! }) { try! $0.insertKeyFrame($1, Self.vector2($2), $3) }
            case 3:
                try! set.insertVector3("v", Self.vector3(values[0]))
                animation = frames({ try! compositor.createVector3KeyFrameAnimation()! }) { try! $0.insertKeyFrame($1, Self.vector3($2), $3) }
            default:
                try! set.insertVector4("v", Self.vector4(values[0]))
                animation = frames({ try! compositor.createVector4KeyFrameAnimation()! }) { try! $0.insertKeyFrame($1, Self.vector4($2), $3) }
            }
            animation.duration = TimeSpan(duration: Int64(Self.span * 10_000_000))
            try! set.startAnimation("v", animation)
        case .linear, .spring, .discrete:
            break
        }
    }

    private static func vector2(_ v: [Double]) -> Vector2 { Vector2(x: Float(v[0]), y: Float(v[1])) }
    private static func vector3(_ v: [Double]) -> Vector3 { Vector3(x: Float(v[0]), y: Float(v[1]), z: Float(v[2])) }
    private static func vector4(_ v: [Double]) -> Vector4 { Vector4(x: Float(v[0]), y: Float(v[1]), z: Float(v[2]), w: Float(v[3])) }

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
            if eased { steer("o", progress, properties) }
            switch shape {
            case .curve: steer("q", eased ? "s.o" : progress, properties)
            case .keyFrames: steer("v", eased ? "s.o" : progress, properties)
            default: break
            }
        }
        guard condition != self.condition else { return }
        self.condition = condition
        if let condition {
            compute("on", "((\(condition)) ? 1 : 0)")
        } else {
            try! properties.stopAnimation("on")
            try! properties.insertScalar("on", 1)
        }
    }

    private func compute(_ property: String, _ text: String) {
        let expression = try! thread.compositor.createExpressionAnimation(text)!
        try! expression.setReferenceParameter("clock", thread.clock.properties)
        try! properties.startAnimation(property, expression)
    }

    private func steer(_ property: String, _ progress: String, _ properties: CompositionPropertySet) {
        let controller = try! properties.tryGetAnimationController(property)!
        try! controller.pause()
        let expression = try! thread.compositor.createExpressionAnimation(progress)!
        try! expression.setReferenceParameter("clock", thread.clock.properties)
        if eased { try! expression.setReferenceParameter("s", properties) }
        try! controller.startAnimation("Progress", expression)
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
            return width == 1 ? "\(name).v" : "\(name).v.\(["X", "Y", "Z", "W"][component])"
        case .discrete:
            return discrete(component, p)
        }
    }

    private static func blend(_ from: String, _ to: String, _ progress: String) -> String {
        "(\(from) + (\(to) - \(from)) * \(progress))"
    }

    private func discrete(_ component: Int, _ p: String) -> String {
        let n = values.count
        var text = LoomClockTime.number(values[n - 1][component])
        for index in stride(from: n - 2, through: 0, by: -1) {
            let bound = keyTimes.map { $0[index + 1] } ?? Double(index + 1) / Double(n)
            text = "((\(p) >= \(LoomClockTime.number(bound))) ?\(text) : \(LoomClockTime.number(values[index][component])))"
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
        try! properties.stopAnimation("p")
        if condition != nil { try! properties.stopAnimation("on") }
        if eased { try! properties.stopAnimation("o") }
        switch shape {
        case .curve: try! properties.stopAnimation("q")
        case .keyFrames: try! properties.stopAnimation("v")
        default: break
        }
    }
}
