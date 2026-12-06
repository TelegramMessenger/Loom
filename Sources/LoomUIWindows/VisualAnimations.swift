import Foundation
import LoomGeometry
import LoomUICore
import UWP
import WindowsFoundation

final class LoomVisualAnimations {
    private let visual: Visual
    private let thread: LoomCompositionThread
    private var drivers: [LoomAnimationDriver] = []
    private var used: [LoomAnimationDriver] = []
    private var opacityText: String?
    private var offsetText: String?

    init(visual: Visual, thread: LoomCompositionThread) {
        self.visual = visual
        self.thread = thread
    }

    var isIdle: Bool { drivers.isEmpty && opacityText == nil && offsetText == nil }

    func update(_ layer: LoomCoreLayer, _ changes: LoomLayerChanges) {
        guard changes.contains(.animations) || changes.contains(.timing)
            || changes.contains(.opacity) && opacityText != nil
            || changes.contains(.geometry) && offsetText != nil else { return }
        rebuild(layer)
    }

    func rebuild(_ layer: LoomCoreLayer) {
        let geometry = layer.layerGeometry
        var opacity = LoomAnimatedChannel(Double(layer.opacity))
        var x = LoomAnimatedChannel(Double(geometry.position.x))
        var y = LoomAnimatedChannel(Double(geometry.position.y))
        var z = LoomAnimatedChannel(Double(geometry.zPosition))
        let previous = used
        used = []
        thread.clock.keepAnchored()
        if let time = LoomClockTime.layer(layer, origin: thread.clock.origin) {
            for animation in layer.committedAnimations {
                collect(animation, time, &opacity, &x, &y, &z)
            }
        }
        for driver in drivers where !used.contains(where: { $0 === driver }) { driver.stop() }
        drivers = used
        let changed = previous.count != used.count || !zip(previous, used).allSatisfy { $0 === $1 }
        opacityText = show("Opacity", opacity.animated ? opacity.text : nil, opacityText, changed) {
            $0.opacity = layer.opacity
        }
        let offset = x.animated || y.animated || z.animated ? "Vector3(\(x.text), \(y.text), \(z.text))" : nil
        offsetText = show("Offset", offset, offsetText, changed) {
            $0.offset = Vector3(x: Float(geometry.position.x), y: Float(geometry.position.y), z: Float(geometry.zPosition))
        }
    }

    private func show(_ property: String, _ text: String?, _ shown: String?, _ changed: Bool, model: (Visual) -> Void) -> String? {
        guard let text else {
            if shown != nil {
                try! visual.stopAnimation(property)
                model(visual)
            }
            return nil
        }
        guard changed || text != shown else { return text }
        let expression = try! thread.compositor.createExpressionAnimation(text)!
        try! expression.setReferenceParameter("clock", thread.clock.properties)
        for driver in used {
            if let properties = driver.properties { try! expression.setReferenceParameter(driver.name, properties) }
        }
        try! visual.startAnimation(property, expression)
        return text
    }

    private func collect(_ animation: LoomAnimation, _ time: LoomClockTime, _ opacity: inout LoomAnimatedChannel, _ x: inout LoomAnimatedChannel, _ y: inout LoomAnimatedChannel, _ z: inout LoomAnimatedChannel) {
        if let group = animation as? LoomAnimationGroup {
            guard let children = group.animations, let inner = time.through(LoomPresented.timing(group)) else { return }
            for child in children { collect(child, inner, &opacity, &x, &y, &z) }
            return
        }
        guard let property = animation as? LoomPropertyAnimation, let path = LoomPresented.path(property) else { return }
        if let basic = property as? LoomBasicAnimation, basic.fromValue == nil, basic.toValue == nil, basic.byValue == nil { return }
        switch path {
        case "opacity":
            scalar(property, time, &opacity, component: false)
        case "position":
            guard let leaf = LoomPresented.leaf(property, running: CGPoint(x: 0, y: 0), decode: LoomPresented.point) else { return }
            let values = leaf.model.values.map { [Double($0.x), Double($0.y)] }
            guard let driver = drive(property, leaf.model, values, time) else { return }
            x.apply(driver, leaf, 0, values)
            y.apply(driver, leaf, 1, values)
        case "position.x":
            scalar(property, time, &x, component: true)
        case "position.y":
            scalar(property, time, &y, component: true)
        case "zPosition":
            scalar(property, time, &z, component: false)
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
        driver.condition = local.condition
        driver.drive(local.progress(over: model.timing.duration))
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
        text = driver.condition.map { "((\($0)) ? \(next) : \(text))" } ?? next
        animated = true
    }
}

final class LoomAnimationDriver {
    let animation: LoomAnimation
    private(set) var properties: CompositionPropertySet?
    var name = ""
    var condition: String?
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
        var properties: CompositionPropertySet?
        func set() -> CompositionPropertySet {
            if let properties { return properties }
            let created = try! compositor.createPropertySet()!
            properties = created
            return created
        }
        if let overall = model.overall, eased {
            let set = set()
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
            let set = set()
            try! set.insertScalar("q", 0)
            let frames = try! compositor.createScalarKeyFrameAnimation()!
            try! frames.insertKeyFrame(0, 0, Self.easing(.linear, compositor))
            try! frames.insertKeyFrame(1, 1, Self.easing(function, compositor))
            frames.duration = TimeSpan(duration: Int64(Self.span * 10_000_000))
            try! set.startAnimation("q", frames)
        case .keyFrames:
            let set = set()
            let times = keyTimes ?? values.indices.map { values.count > 1 ? Double($0) / Double(values.count - 1) : 0 }
            func curve(_ index: Int) -> LoomTimingFunction {
                guard !model.curves.isEmpty, case let .timing(function) = model.curves[min(index, model.curves.count - 1)] else { return .linear }
                return function
            }
            if width == 1 {
                try! set.insertScalar("v", Float(values[0][0]))
                let frames = try! compositor.createScalarKeyFrameAnimation()!
                if times[0] > 0 { try! frames.insertKeyFrame(0, Float(values[0][0]), Self.easing(.linear, compositor)) }
                for index in values.indices {
                    try! frames.insertKeyFrame(Float(times[index]), Float(values[index][0]), Self.easing(index == 0 ? .linear : curve(index - 1), compositor))
                }
                frames.duration = TimeSpan(duration: Int64(Self.span * 10_000_000))
                try! set.startAnimation("v", frames)
            } else {
                func vector(_ value: [Double]) -> Vector2 { Vector2(x: Float(value[0]), y: Float(value[1])) }
                try! set.insertVector2("v", vector(values[0]))
                let frames = try! compositor.createVector2KeyFrameAnimation()!
                if times[0] > 0 { try! frames.insertKeyFrame(0, vector(values[0]), Self.easing(.linear, compositor)) }
                for index in values.indices {
                    try! frames.insertKeyFrame(Float(times[index]), vector(values[index]), Self.easing(index == 0 ? .linear : curve(index - 1), compositor))
                }
                frames.duration = TimeSpan(duration: Int64(Self.span * 10_000_000))
                try! set.startAnimation("v", frames)
            }
        case .linear, .spring, .discrete:
            break
        }
        self.properties = properties
    }

    private static func easing(_ function: LoomTimingFunction, _ compositor: Compositor) -> CompositionEasingFunction {
        if function.isLinear { return try! compositor.createLinearEasingFunction()! }
        return try! compositor.createCubicBezierEasingFunction(
            Vector2(x: Float(function.x1), y: Float(function.y1)),
            Vector2(x: Float(function.x2), y: Float(function.y2))
        )!
    }

    func drive(_ progress: String) {
        guard progress != self.progress else { return }
        self.progress = progress
        guard let properties else { return }
        if eased { steer("o", progress, properties) }
        switch shape {
        case .curve: steer("q", eased ? "s.o" : progress, properties)
        case .keyFrames: steer("v", eased ? "s.o" : progress, properties)
        default: break
        }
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
        let p = eased ? "\(name).o" : progress ?? "0"
        switch shape {
        case .linear:
            return Self.blend(from, to, p)
        case .curve:
            return Self.blend(from, to, "\(name).q")
        case let .spring(spring):
            return Self.blend(from, to, Self.spring(spring, "(\(p) * \(LoomClockTime.number(duration)))"))
        case .keyFrames:
            return width == 1 ? "\(name).v" : "\(name).v.\(component == 0 ? "X" : "Y")"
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
        guard let properties else { return }
        if eased { try! properties.stopAnimation("o") }
        switch shape {
        case .curve: try! properties.stopAnimation("q")
        case .keyFrames: try! properties.stopAnimation("v")
        default: break
        }
        self.properties = nil
    }
}
