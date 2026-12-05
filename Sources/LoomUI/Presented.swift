import QuartzCore
import LoomGeometry
import LoomUICore

package enum LoomPresented {
    package static func opacity(_ layer: CALayer, at time: CFTimeInterval? = nil) -> Float {
        let value = evaluate(layer, layer.animationKeys(), time, Double(layer.opacity), "opacity", decode: number) { _, _, _ in nil }
        return Float(value ?? Double(layer.presentation()?.opacity ?? layer.opacity))
    }

    package static func position(_ layer: CALayer, at time: CFTimeInterval? = nil) -> CGPoint {
        position(layer, layer.animationKeys(), time)
    }

    private static func position(_ layer: CALayer, _ keys: [String]?, _ time: CFTimeInterval?) -> CGPoint {
        let value = evaluate(layer, keys, time, layer.position, "position", decode: point) { v, component, x in
            switch component {
            case "x": return apply(&v.x, x)
            case "y": return apply(&v.y, x)
            default: return nil
            }
        }
        return value ?? layer.presentation()?.position ?? layer.position
    }

    package static func bounds(_ layer: CALayer, at time: CFTimeInterval? = nil) -> CGRect {
        bounds(layer, layer.animationKeys(), time)
    }

    private static func bounds(_ layer: CALayer, _ keys: [String]?, _ time: CFTimeInterval?) -> CGRect {
        let value = evaluate(layer, keys, time, layer.bounds, "bounds", decode: rect) { v, component, x in
            switch component {
            case "origin.x": return apply(&v.origin.x, x)
            case "origin.y": return apply(&v.origin.y, x)
            case "size.width": return apply(&v.size.width, x)
            case "size.height": return apply(&v.size.height, x)
            default: return nil
            }
        }
        return value ?? layer.presentation()?.bounds ?? layer.bounds
    }

    package static func transform(_ layer: CALayer, at time: CFTimeInterval? = nil) -> CATransform3D {
        matrix(layer, layer.animationKeys(), "transform", \.transform, time)
    }

    package static func sublayerTransform(_ layer: CALayer, at time: CFTimeInterval? = nil) -> CATransform3D {
        matrix(layer, layer.animationKeys(), "sublayerTransform", \.sublayerTransform, time)
    }

    private static func matrix(_ layer: CALayer, _ keys: [String]?, _ keyPath: String, _ property: KeyPath<CALayer, CATransform3D>, _ time: CFTimeInterval?) -> CATransform3D {
        let model = layer[keyPath: property]
        guard let keys, !keys.isEmpty else { return model }
        let value = componentsOverAFlip(layer, keys, keyPath, model) ? nil : evaluate(layer, keys, time, LoomTransform3D(model), keyPath, decode: matrix) { v, component, x in
            guard var c = LoomTransformComponents(v), let current = c[component: component] else { return nil }
            c[component: component] = x.additive ? current + x.value : x.value
            v = c.recomposed()
            return true
        }
        return value?.caTransform ?? layer.presentation()?[keyPath: property] ?? model
    }

    package static func frame(_ layer: CALayer, at time: CFTimeInterval? = nil) -> CGRect {
        guard let keys = layer.animationKeys(), !keys.isEmpty else { return layer.frame }
        let at = time ?? CACurrentMediaTime()
        let anchored = !keys.contains("anchorPoint") && !keys.contains("anchorPointZ")
        let value = anchored ? LoomLayerGeometry.frame(position: position(layer, keys, at), size: bounds(layer, keys, at).size, anchor: layer.anchorPoint, anchorZ: layer.anchorPointZ,
                                                       transform: LoomTransform3D(matrix(layer, keys, "transform", \.transform, at))) : nil
        return value ?? layer.presentation()?.frame ?? layer.frame
    }

    package static func convert(_ rect: CGRect, from layer: CALayer, to target: CALayer, at time: CFTimeInterval? = nil) -> CGRect {
        let value = walk(rect, layer, target, time ?? CACurrentMediaTime())
        return value ?? throughPresentation(rect, layer, target) ?? target.convert(rect, from: layer)
    }

    package static func convert(_ point: CGPoint, from layer: CALayer, to target: CALayer, at time: CFTimeInterval? = nil) -> CGPoint {
        convert(CGRect(origin: point, size: .zero), from: layer, to: target, at: time).origin
    }

    private static func throughPresentation(_ rect: CGRect, _ layer: CALayer, _ ancestor: CALayer) -> CGRect? {
        guard let source = layer.presentation(), let target = ancestor.presentation() else { return nil }
        return target.convert(rect, from: source)
    }

    private static func animates(_ layer: CALayer, _ keyPath: String) -> Bool {
        guard let keys = layer.animationKeys() else { return false }
        for key in keys {
            guard let a = layer.animation(forKey: key) else { continue }
            if animates(a, keyPath) { return true }
        }
        return false
    }

    private static func animates(_ a: CAAnimation, _ keyPath: String) -> Bool {
        if let group = a as? CAAnimationGroup { return group.animations?.contains { animates($0, keyPath) } ?? false }
        if a is CATransition { return true }
        return path(a)?.hasPrefix(keyPath) ?? false
    }

    private struct Step {
        let bounds: CGRect
        let position: CGPoint
        let m: LoomTransform3D
        let anchor: CGPoint
        let z: CGFloat
        let flipped: Bool

        init?(_ l: CALayer, _ time: CFTimeInterval) {
            guard let parent = l.superlayer, CATransform3DIsIdentity(parent.sublayerTransform), !animates(parent, "sublayerTransform"), !animates(l, "anchorPoint") else { return nil }
            bounds = LoomPresented.bounds(l, at: time)
            position = LoomPresented.position(l, at: time)
            m = LoomTransform3D(transform(l, at: time))
            anchor = CGPoint(x: bounds.minX + l.anchorPoint.x * bounds.width, y: bounds.minY + l.anchorPoint.y * bounds.height)
            z = -l.anchorPointZ
            flipped = l.isGeometryFlipped
        }

        func up(_ p: CGPoint) -> CGPoint? {
            let x = p.x - anchor.x, y = (flipped ? bounds.minY + bounds.maxY - p.y : p.y) - anchor.y
            let w = x * m.m14 + y * m.m24 + z * m.m34 + m.m44
            guard w > 0 else { return nil }
            return CGPoint(x: position.x + (x * m.m11 + y * m.m21 + z * m.m31 + m.m41) / w, y: position.y + (x * m.m12 + y * m.m22 + z * m.m32 + m.m42) / w)
        }

        func down(_ q: CGPoint) -> CGPoint? {
            let det = m.m11 * m.m22 - m.m12 * m.m21
            guard m.m14 == 0, m.m24 == 0, m.m34 == 0, m.m44 == 1, det != 0 else { return nil }
            let vx = q.x - position.x - z * m.m31 - m.m41, vy = q.y - position.y - z * m.m32 - m.m42
            let x = (vx * m.m22 - vy * m.m21) / det + anchor.x, y = (vy * m.m11 - vx * m.m12) / det + anchor.y
            return CGPoint(x: x, y: flipped ? bounds.minY + bounds.maxY - y : y)
        }
    }

    private static func encloses(_ outer: CALayer, _ inner: CALayer) -> Bool {
        var l: CALayer? = inner
        while let x = l {
            if x === outer { return true }
            l = x.superlayer
        }
        return false
    }

    private static func walk(_ rect: CGRect, _ layer: CALayer, _ target: CALayer, _ time: CFTimeInterval) -> CGRect? {
        var corners = (CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY))
        var l = layer
        while !encloses(l, target) {
            guard let step = Step(l, time), let parent = l.superlayer,
                  let a = step.up(corners.0), let b = step.up(corners.1), let c = step.up(corners.2), let d = step.up(corners.3) else { return nil }
            corners = (a, b, c, d)
            l = parent
        }
        var below: [CALayer] = []
        var t = target
        while t !== l {
            below.append(t)
            guard let parent = t.superlayer else { return nil }
            t = parent
        }
        for x in below.reversed() {
            guard let step = Step(x, time), let a = step.down(corners.0), let b = step.down(corners.1), let c = step.down(corners.2), let d = step.down(corners.3) else { return nil }
            corners = (a, b, c, d)
        }
        let minX = min(corners.0.x, corners.1.x, corners.2.x, corners.3.x), maxX = max(corners.0.x, corners.1.x, corners.2.x, corners.3.x)
        let minY = min(corners.0.y, corners.1.y, corners.2.y, corners.3.y), maxY = max(corners.0.y, corners.1.y, corners.2.y, corners.3.y)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    package static func value(_ layer: CALayer, _ key: String) -> Any? {
        switch key {
        case "position": return NSValue(point: position(layer))
        case "bounds": return NSValue(rect: bounds(layer))
        case "transform": return NSValue(caTransform3D: transform(layer))
        case "opacity": return NSNumber(value: opacity(layer))
        default: break
        }
        let model = layer.value(forKeyPath: key)
        if model is NSNumber { return NSNumber(value: Double(number(layer, key))) }
        if let model, CFGetTypeID(model as CFTypeRef) == CGColor.typeID { return color(layer, key) }
        if model == nil, animatesColor(layer, key) { return nil }
        return (layer.presentation() ?? layer).value(forKeyPath: key)
    }

    package static func number(_ layer: CALayer, _ keyPath: String, at time: CFTimeInterval? = nil) -> CGFloat {
        let model = (layer.value(forKeyPath: keyPath) as? NSNumber)?.doubleValue ?? 0
        let value = evaluate(layer, layer.animationKeys(), time, model, keyPath, decode: number) { _, _, _ in nil }
        return CGFloat(value ?? ((layer.presentation() ?? layer).value(forKeyPath: keyPath) as? NSNumber)?.doubleValue ?? model)
    }

    package static func color(_ layer: CALayer, _ keyPath: String, at time: CFTimeInterval? = nil) -> CGColor? {
        guard let raw = layer.value(forKeyPath: keyPath) else { return nil }
        guard let keys = layer.animationKeys(), !keys.isEmpty else { return cgColor(raw: raw) }
        guard let value = shownColor(layer, keys, keyPath, time) else { return cgColor(raw: (layer.presentation() ?? layer).value(forKeyPath: keyPath)) }
        return cgColor(value)
    }

    private static func shownColor(_ layer: CALayer, _ keys: [String], _ keyPath: String, _ time: CFTimeInterval?) -> LoomColorValue? {
        guard let model = color(layer.value(forKeyPath: keyPath)) else { return nil }
        return evaluate(layer, keys, time, model, keyPath, decode: color) { _, _, _ in nil }
    }

    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)

    private static func animatesColor(_ layer: CALayer, _ key: String) -> Bool {
        layer.animationKeys()?.contains { name in
            guard let a = layer.animation(forKey: name) as? CABasicAnimation, path(a) == key, let v = a.fromValue ?? a.toValue else { return false }
            return CFGetTypeID(v as CFTypeRef) == CGColor.typeID
        } ?? false
    }

    private static func color(_ v: Any?) -> LoomColorValue? {
        guard let v, let sRGB, CFGetTypeID(v as CFTypeRef) == CGColor.typeID else { return nil }
        let c = v as! CGColor
        guard let k = c.converted(to: sRGB, intent: .defaultIntent, options: nil)?.components, k.count == 4 else { return nil }
        return LoomColorValue(red: Double(k[0]), green: Double(k[1]), blue: Double(k[2]), alpha: Double(k[3]))
    }

    private static func cgColor(raw: Any?) -> CGColor? {
        guard let raw, CFGetTypeID(raw as CFTypeRef) == CGColor.typeID else { return nil }
        return (raw as! CGColor)
    }

    private static func cgColor(_ c: LoomColorValue) -> CGColor? {
        guard let sRGB else { return nil }
        return CGColor(colorSpace: sRGB, components: [CGFloat(c.red), CGFloat(c.green), CGFloat(c.blue), CGFloat(c.alpha)])
    }

    private static func componentsOverAFlip(_ layer: CALayer, _ keys: [String], _ keyPath: String, _ transform: CATransform3D) -> Bool {
        guard keys.contains(where: { layer.animation(forKey: $0).map { animatesComponent($0, keyPath) } ?? false }) else { return false }
        let model = LoomTransform3D(transform)
        var flips = false
        for key in keys {
            guard let a = layer.animation(forKey: key) else { continue }
            scan(a, keyPath, model, &flips)
        }
        return flips
    }

    private static func animatesComponent(_ a: CAAnimation, _ keyPath: String) -> Bool {
        if let group = a as? CAAnimationGroup { return group.animations?.contains { animatesComponent($0, keyPath) } ?? false }
        guard let path = path(a) else { return false }
        return path.hasPrefix(keyPath) && path.dropFirst(keyPath.count).first == "."
    }

    private static func scan(_ a: CAAnimation, _ keyPath: String, _ model: LoomTransform3D, _ flips: inout Bool) {
        if let group = a as? CAAnimationGroup {
            for child in group.animations ?? [] { scan(child, keyPath, model, &flips) }
            return
        }
        guard let property = a as? CAPropertyAnimation, path(a) == keyPath else { return }
        let ends: [Any?]
        if let k = property as? CAKeyframeAnimation { ends = k.values ?? [] }
        else if let b = property as? CABasicAnimation { ends = [b.fromValue, b.toValue] }
        else { return }
        var first: Int?
        for end in ends {
            guard let d = LoomDecomposedTransform(matrix(end) ?? model) else { continue }
            let signs = (d.scale.x < 0 ? 1 : 0) | (d.scale.y < 0 ? 2 : 0) | (d.scale.z < 0 ? 4 : 0)
            if let first, first != signs { flips = true }
            if first == nil { first = signs }
        }
    }

    private struct ComponentStep {
        var additive: Bool
        var value: Double
    }

    private static func apply(_ target: inout CGFloat, _ step: ComponentStep) -> Bool {
        target = step.additive ? target + CGFloat(step.value) : CGFloat(step.value)
        return true
    }

    private static func number(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }

    private static func point(_ v: Any?) -> CGPoint? { (v as? NSValue)?.pointValue }

    private static func rect(_ v: Any?) -> CGRect? { (v as? NSValue)?.rectValue }

    private static func matrix(_ v: Any?) -> LoomTransform3D? {
        guard let v = v as? NSValue, String(cString: v.objCType).hasPrefix("{CATransform3D") else { return nil }
        return LoomTransform3D(v.caTransform3DValue)
    }

    private static func evaluate<V: LoomAnimatable>(_ layer: CALayer, _ keys: [String]?, _ at: CFTimeInterval?, _ model: V, _ keyPath: String, decode: (Any?) -> V?, component: (inout V, String, ComponentStep) -> Bool?) -> V? {
        guard let keys, !keys.isEmpty else { return model }
        let time = layer.convertTime(at ?? CACurrentMediaTime(), from: nil)
        var v = model
        var parents: [LoomMediaTiming] = []
        for key in keys {
            guard let a = layer.animation(forKey: key) else { continue }
            guard step(a, &v, &parents, time, keyPath, decode, component, start: a.beginTime == 0 ? time : nil) else { return nil }
        }
        return v
    }

    private static func step<V: LoomAnimatable>(_ a: CAAnimation, _ v: inout V, _ parents: inout [LoomMediaTiming], _ time: Double, _ keyPath: String, _ decode: (Any?) -> V?, _ component: (inout V, String, ComponentStep) -> Bool?, start: Double? = nil) -> Bool {
        if let group = a as? CAAnimationGroup {
            guard let children = group.animations else { return true }
            var t = timing(group)
            if let start { t.begin = start }
            parents.append(t)
            defer { parents.removeLast() }
            for child in children { guard step(child, &v, &parents, time, keyPath, decode, component) else { return false } }
            return true
        }
        guard let property = a as? CAPropertyAnimation, let path = path(a) else { return !(a is CATransition) }
        if path == keyPath {
            if let b = property as? CABasicAnimation, b.fromValue == nil, b.toValue == nil, b.byValue == nil { return true }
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
        if let b = property as? CABasicAnimation, b.fromValue == nil || b.toValue == nil { return false }
        guard var model = built(property, running: 0.0, decode: number) else { return false }
        if let start { model.timing.begin = start }
        model.parents = parents
        guard let x = model.value(at: time) else { return true }
        _ = component(&v, name, ComponentStep(additive: property.isAdditive, value: x))
        return true
    }

    private final class Decoded {
        let animation: CAAnimation
        let path: String?
        var built: AnyObject?

        init(_ animation: CAAnimation) {
            self.animation = animation
            path = (animation as? CAPropertyAnimation)?.keyPath.map { var p = $0; p.makeContiguousUTF8(); return p }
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

    private static func path(_ a: CAAnimation) -> String? {
        decoded(a)?.path ?? (a as? CAPropertyAnimation)?.keyPath
    }

    private static func decoded(_ a: CAAnimation) -> Decoded? {
        guard Thread.isMainThread else { return nil }
        if let hit = decodedAnimations[ObjectIdentifier(a)] { return hit }
        if decodedAnimations.count >= 512 { decodedAnimations.removeAll(keepingCapacity: true) }
        let d = Decoded(a)
        decodedAnimations[ObjectIdentifier(a)] = d
        return d
    }

    private static func built<V: LoomAnimatable>(_ a: CAPropertyAnimation, running: V, decode: (Any?) -> V?) -> LoomAnimationModel<V>? {
        let entry = decoded(a)
        let b: Built<V>
        if let hit = entry?.built as? Built<V> {
            b = hit
        } else {
            let basic = a as? CABasicAnimation
            b = Built(model(a, running: running, decode: decode), runningFrom: basic?.fromValue == nil && basic != nil, runningTo: basic?.toValue == nil && basic != nil)
            entry?.built = b
        }
        guard var m = b.model else { return nil }
        m.timing.begin = a.beginTime
        if b.runningFrom { m.values[0] = running }
        if b.runningTo { m.values[m.values.count - 1] = running }
        return m
    }

    private static func timing(_ a: CAAnimation) -> LoomMediaTiming {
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

    private static func function(_ f: CAMediaTimingFunction?) -> LoomTimingFunction? {
        guard let f else { return nil }
        let t = LoomResidualCurve.timing(f)
        return t.isLinear ? nil : t
    }

    private static func model<V: LoomAnimatable>(_ a: CAPropertyAnimation, running: V, decode: (Any?) -> V?) -> LoomAnimationModel<V>? {
        var m: LoomAnimationModel<V>
        if let k = a as? CAKeyframeAnimation {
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
        } else if let b = a as? CABasicAnimation {
            guard b.byValue == nil else { return nil }
            let from = b.fromValue.flatMap(decode), to = b.toValue.flatMap(decode)
            guard b.fromValue == nil || from != nil, b.toValue == nil || to != nil, from != nil || to != nil else { return nil }
            if b.isAdditive, from == nil || to == nil { return nil }
            if let s = b as? CASpringAnimation {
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
