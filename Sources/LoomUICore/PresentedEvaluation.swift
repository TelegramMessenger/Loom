import Foundation
import LoomGeometry
#if canImport(QuartzCore)
import LoomPlatform
import QuartzCore
#endif

package enum LoomPresented {
    package struct ComponentStep {
        package var additive: Bool
        package var value: Double
    }

    package static func apply(_ target: inout CGFloat, _ step: ComponentStep) -> Bool {
        target = step.additive ? target + CGFloat(step.value) : CGFloat(step.value)
        return true
    }

    package static func noComponent<V>(_ v: inout V, _ component: String, _ step: ComponentStep) -> Bool? { nil }

    package static func pointComponent(_ v: inout CGPoint, _ component: String, _ step: ComponentStep) -> Bool? {
        switch component {
        case "x": return apply(&v.x, step)
        case "y": return apply(&v.y, step)
        default: return nil
        }
    }

    package static func rectComponent(_ v: inout CGRect, _ component: String, _ step: ComponentStep) -> Bool? {
        switch component {
        case "origin.x": return apply(&v.origin.x, step)
        case "origin.y": return apply(&v.origin.y, step)
        case "size.width": return apply(&v.size.width, step)
        case "size.height": return apply(&v.size.height, step)
        default: return nil
        }
    }

    package static func matrixComponent(_ v: inout LoomTransform3D, _ component: String, _ step: ComponentStep) -> Bool? {
        guard var c = LoomTransformComponents(v), let current = c[component: component] else { return nil }
        c[component: component] = step.additive ? current + step.value : step.value
        v = c.recomposed()
        return true
    }

    package static func sizeComponent(_ v: inout CGSize, _ component: String, _ step: ComponentStep) -> Bool? {
        switch component {
        case "width": return apply(&v.width, step)
        case "height": return apply(&v.height, step)
        default: return nil
        }
    }

    package static func number(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }

    private static let sRGB = LoomCGColorSpace(name: LoomCGColorSpace.sRGB)

    package static func color(_ v: Any?) -> LoomColorValue? {
        guard let c = colorObject(v), let sRGB, let k = c.converted(to: sRGB, intent: .defaultIntent, options: nil)?.components, k.count == 4 else { return nil }
        return LoomColorValue(red: Double(k[0]), green: Double(k[1]), blue: Double(k[2]), alpha: Double(k[3]))
    }

    package static func platformColor(_ c: LoomColorValue) -> LoomCGColor? {
        guard let sRGB else { return nil }
        return LoomCGColor(colorSpace: sRGB, components: [CGFloat(c.red), CGFloat(c.green), CGFloat(c.blue), CGFloat(c.alpha)])
    }

    #if canImport(QuartzCore)
    package static func point(_ v: Any?) -> CGPoint? { (v as? NSValue)?.pointValue }

    package static func rect(_ v: Any?) -> CGRect? { (v as? NSValue)?.rectValue }

    package static func size(_ v: Any?) -> CGSize? { (v as? NSValue)?.sizeValue }

    private static func colorObject(_ v: Any?) -> LoomCGColor? {
        guard let v, CFGetTypeID(v as CFTypeRef) == LoomCGColor.typeID else { return nil }
        return (v as! LoomCGColor)
    }

    package static func matrix(_ v: Any?) -> LoomTransform3D? {
        guard let v = v as? NSValue, String(cString: v.objCType).hasPrefix("{CATransform3D") else { return nil }
        return LoomTransform3D(v.caTransform3DValue)
    }
    #else
    package static func point(_ v: Any?) -> CGPoint? { v as? CGPoint ?? (v as? NSValue)?.pointValue }

    package static func rect(_ v: Any?) -> CGRect? { v as? CGRect ?? (v as? NSValue)?.rectValue }

    package static func size(_ v: Any?) -> CGSize? { v as? CGSize ?? (v as? NSValue)?.sizeValue }

    private static func colorObject(_ v: Any?) -> LoomCGColor? { v as? LoomCGColor }

    package static func matrix(_ v: Any?) -> LoomTransform3D? { v as? LoomTransform3D }
    #endif

    package static func evaluate<V: LoomAnimatable>(_ layer: LoomCALayer, _ keys: [String]?, _ at: Double?, _ model: V, _ keyPath: String, decode: (Any?) -> V?, component: (inout V, String, ComponentStep) -> Bool?) -> V? {
        guard let keys, !keys.isEmpty else { return model }
        let time = layer.convertTime(at ?? LoomCACurrentMediaTime(), from: nil)
        var v = model
        var parents: [LoomMediaTiming] = []
        for key in keys {
            guard let a = layer.animation(forKey: key) else { continue }
            guard step(a, &v, &parents, time, keyPath, decode, component, start: a.beginTime == 0 ? time : nil) else { return nil }
        }
        return v
    }

    private static func step<V: LoomAnimatable>(_ a: LoomCAAnimation, _ v: inout V, _ parents: inout [LoomMediaTiming], _ time: Double, _ keyPath: String, _ decode: (Any?) -> V?, _ component: (inout V, String, ComponentStep) -> Bool?, start: Double? = nil) -> Bool {
        if let group = a as? LoomCAAnimationGroup {
            guard let children = group.animations else { return true }
            var t = timing(group)
            if let start { t.begin = start }
            parents.append(t)
            defer { parents.removeLast() }
            for child in children { guard step(child, &v, &parents, time, keyPath, decode, component) else { return false } }
            return true
        }
        guard let property = a as? LoomCAPropertyAnimation, let path = path(a) else { return !(a is LoomCATransition) }
        if path == keyPath {
            if let b = property as? LoomCABasicAnimation, b.fromValue == nil, b.toValue == nil, b.byValue == nil { return true }
            guard var model = built(property, running: v, decode: decode) else { return false }
            if let start { model.timing.begin = start }
            model.parents = parents
            guard let x = model.value(at: time) else { return true }
            v = model.additive ? v.adding(x) : x
            return true
        }
        guard path.hasPrefix(keyPath), path.dropFirst(keyPath.count).first == "." else { return true }
        let name = String(path.dropFirst(keyPath.count + 1))
        var probe = v
        guard component(&probe, name, ComponentStep(additive: true, value: 0)) != nil else { return false }
        if let b = property as? LoomCABasicAnimation, b.fromValue == nil || b.toValue == nil { return false }
        guard var model = built(property, running: 0.0, decode: number) else { return false }
        if let start { model.timing.begin = start }
        model.parents = parents
        guard let x = model.value(at: time) else { return true }
        _ = component(&v, name, ComponentStep(additive: property.isAdditive, value: x))
        return true
    }

    private final class Decoded {
        let animation: LoomCAAnimation
        let path: String?
        var built: AnyObject?

        init(_ animation: LoomCAAnimation) {
            self.animation = animation
            path = (animation as? LoomCAPropertyAnimation)?.keyPath.map { var p = $0; p.makeContiguousUTF8(); return p }
        }
    }

    private final class Built<V: LoomAnimatable> {
        let model: LoomAnimationModel<V>?
        let runningFrom: Bool
        let runningTo: Bool

        init(_ model: LoomAnimationModel<V>?, runningFrom: Bool, runningTo: Bool) {
            self.model = model
            self.runningFrom = runningFrom
            self.runningTo = runningTo
        }
    }

    private static var decodedAnimations: [ObjectIdentifier: Decoded] = [:]

    package static func path(_ a: LoomCAAnimation) -> String? {
        decoded(a)?.path ?? (a as? LoomCAPropertyAnimation)?.keyPath
    }

    private static func decoded(_ a: LoomCAAnimation) -> Decoded? {
        guard Thread.isMainThread else { return nil }
        if let hit = decodedAnimations[ObjectIdentifier(a)] { return hit }
        if decodedAnimations.count >= 512 { decodedAnimations.removeAll(keepingCapacity: true) }
        let d = Decoded(a)
        decodedAnimations[ObjectIdentifier(a)] = d
        return d
    }

    private static func built<V: LoomAnimatable>(_ a: LoomCAPropertyAnimation, running: V, decode: (Any?) -> V?) -> LoomAnimationModel<V>? {
        let entry = decoded(a)
        let b: Built<V>
        if let hit = entry?.built as? Built<V> {
            b = hit
        } else {
            let basic = a as? LoomCABasicAnimation
            b = Built(model(a, running: running, decode: decode), runningFrom: basic?.fromValue == nil && basic != nil, runningTo: basic?.toValue == nil && basic != nil)
            entry?.built = b
        }
        guard var m = b.model else { return nil }
        m.timing.begin = a.beginTime
        if b.runningFrom { m.values[0] = running }
        if b.runningTo { m.values[m.values.count - 1] = running }
        return m
    }

    package struct Leaf<V: LoomAnimatable> {
        package let model: LoomAnimationModel<V>
        package let runningFrom: Bool
        package let runningTo: Bool
    }

    package static func leaf<V: LoomAnimatable>(_ a: LoomCAPropertyAnimation, running: V, decode: (Any?) -> V?) -> Leaf<V>? {
        let basic = a as? LoomCABasicAnimation
        guard let model = built(a, running: running, decode: decode) else { return nil }
        return Leaf(model: model, runningFrom: basic != nil && basic?.fromValue == nil, runningTo: basic != nil && basic?.toValue == nil)
    }

    package static func timing(_ a: LoomCAAnimation) -> LoomMediaTiming {
        var t = LoomMediaTiming(begin: a.beginTime, duration: a.duration == 0 ? 0.25 : a.duration)
        t.speed = Double(a.speed)
        t.timeOffset = a.timeOffset
        t.repeatCount = Double(a.repeatCount)
        t.repeatDuration = a.repeatDuration
        t.autoreverses = a.autoreverses
        t.removedOnCompletion = a.isRemovedOnCompletion
        switch a.fillMode {
        case .backwards: t.fill = .backwards
        case .forwards: t.fill = .forwards
        case .both: t.fill = .both
        default: t.fill = .removed
        }
        return t
    }

    private static func function(_ f: LoomCAMediaTimingFunction?) -> LoomTimingFunction? {
        guard let f else { return nil }
        let t = LoomResidualCurve.timing(f)
        return t.isLinear ? nil : t
    }

    private static func model<V: LoomAnimatable>(_ a: LoomCAPropertyAnimation, running: V, decode: (Any?) -> V?) -> LoomAnimationModel<V>? {
        var m: LoomAnimationModel<V>
        if let k = a as? LoomCAKeyframeAnimation {
            guard k.path == nil, let raw = k.values, !raw.isEmpty else { return nil }
            var values: [V] = []
            values.reserveCapacity(raw.count)
            for r in raw {
                guard let x = decode(r) else { return nil }
                values.append(x)
            }
            let curves: [LoomAnimationCurve] = (k.timingFunctions ?? []).map { .timing(function($0) ?? .linear) }
            m = LoomAnimationModel(keyFrames: values, keyTimes: k.keyTimes?.map { $0.doubleValue }, curves: curves, begin: 0, duration: 0)
            switch k.calculationMode {
            case .linear: break
            case .discrete: m.discrete = true
            default: return nil
            }
            m.overall = function(k.timingFunction)
        } else if let b = a as? LoomCABasicAnimation {
            guard b.byValue == nil else { return nil }
            let from = b.fromValue.flatMap(decode), to = b.toValue.flatMap(decode)
            guard b.fromValue == nil || from != nil, b.toValue == nil || to != nil, from != nil || to != nil else { return nil }
            if b.isAdditive, from == nil || to == nil { return nil }
            if let s = b as? LoomCASpringAnimation {
                let spring = LoomSpringCurve(mass: Double(s.mass), stiffness: Double(s.stiffness), damping: Double(s.damping), initialVelocity: Double(s.initialVelocity))
                m = LoomAnimationModel(from: from ?? running, to: to ?? running, curve: .spring(spring), begin: 0, duration: 0)
                m.overall = function(s.timingFunction)
            } else {
                m = LoomAnimationModel(from: from ?? running, to: to ?? running, curve: .timing(function(b.timingFunction) ?? .linear), begin: 0, duration: 0)
            }
        } else {
            return nil
        }
        m.timing = timing(a)
        m.additive = a.isAdditive
        return m
    }
}
