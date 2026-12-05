import QuartzCore
import LoomGeometry
import LoomUICore

extension LoomPresented {
    package static func opacity(_ layer: LoomCALayer, at time: CFTimeInterval? = nil) -> Float {
        let value = evaluate(layer, layer.animationKeys(), time, Double(layer.opacity), "opacity", decode: number, component: noComponent)
        return Float(value ?? Double(layer.presentation()?.opacity ?? layer.opacity))
    }

    package static func position(_ layer: LoomCALayer, at time: CFTimeInterval? = nil) -> CGPoint {
        position(layer, layer.animationKeys(), time)
    }

    private static func position(_ layer: LoomCALayer, _ keys: [String]?, _ time: CFTimeInterval?) -> CGPoint {
        let value = evaluate(layer, keys, time, layer.position, "position", decode: point, component: pointComponent)
        return value ?? layer.presentation()?.position ?? layer.position
    }

    package static func bounds(_ layer: LoomCALayer, at time: CFTimeInterval? = nil) -> CGRect {
        bounds(layer, layer.animationKeys(), time)
    }

    private static func bounds(_ layer: LoomCALayer, _ keys: [String]?, _ time: CFTimeInterval?) -> CGRect {
        let value = evaluate(layer, keys, time, layer.bounds, "bounds", decode: rect, component: rectComponent)
        return value ?? layer.presentation()?.bounds ?? layer.bounds
    }

    package static func transform(_ layer: LoomCALayer, at time: CFTimeInterval? = nil) -> CATransform3D {
        matrix(layer, layer.animationKeys(), "transform", \.transform, time)
    }

    package static func sublayerTransform(_ layer: LoomCALayer, at time: CFTimeInterval? = nil) -> CATransform3D {
        matrix(layer, layer.animationKeys(), "sublayerTransform", \.sublayerTransform, time)
    }

    private static func matrix(_ layer: LoomCALayer, _ keys: [String]?, _ keyPath: String, _ property: KeyPath<LoomCALayer, CATransform3D>, _ time: CFTimeInterval?) -> CATransform3D {
        let model = layer[keyPath: property]
        guard let keys, !keys.isEmpty else { return model }
        let value = componentsOverAFlip(layer, keys, keyPath, model) ? nil : evaluate(layer, keys, time, LoomTransform3D(model), keyPath, decode: matrix, component: matrixComponent)
        return value?.caTransform ?? layer.presentation()?[keyPath: property] ?? model
    }

    package static func frame(_ layer: LoomCALayer, at time: CFTimeInterval? = nil) -> CGRect {
        guard let keys = layer.animationKeys(), !keys.isEmpty else { return layer.frame }
        let at = time ?? LoomCACurrentMediaTime()
        let anchored = !keys.contains("anchorPoint") && !keys.contains("anchorPointZ")
        let value = anchored ? LoomLayerGeometry.frame(position: position(layer, keys, at), size: bounds(layer, keys, at).size, anchor: layer.anchorPoint, anchorZ: layer.anchorPointZ,
                                                       transform: LoomTransform3D(matrix(layer, keys, "transform", \.transform, at))) : nil
        return value ?? layer.presentation()?.frame ?? layer.frame
    }

    package static func convert(_ rect: CGRect, from layer: LoomCALayer, to target: LoomCALayer, at time: CFTimeInterval? = nil) -> CGRect {
        let value = walk(rect, layer, target, time ?? LoomCACurrentMediaTime())
        return value ?? throughPresentation(rect, layer, target) ?? target.convert(rect, from: layer)
    }

    package static func convert(_ point: CGPoint, from layer: LoomCALayer, to target: LoomCALayer, at time: CFTimeInterval? = nil) -> CGPoint {
        convert(CGRect(origin: point, size: .zero), from: layer, to: target, at: time).origin
    }

    private static func throughPresentation(_ rect: CGRect, _ layer: LoomCALayer, _ ancestor: LoomCALayer) -> CGRect? {
        guard let source = layer.presentation(), let target = ancestor.presentation() else { return nil }
        return target.convert(rect, from: source)
    }

    private static func animates(_ layer: LoomCALayer, _ keyPath: String) -> Bool {
        guard let keys = layer.animationKeys() else { return false }
        for key in keys {
            guard let a = layer.animation(forKey: key) else { continue }
            if animates(a, keyPath) { return true }
        }
        return false
    }

    private static func animates(_ a: LoomCAAnimation, _ keyPath: String) -> Bool {
        if let group = a as? LoomCAAnimationGroup { return group.animations?.contains { animates($0, keyPath) } ?? false }
        if a is LoomCATransition { return true }
        return path(a)?.hasPrefix(keyPath) ?? false
    }

    private struct Step {
        let bounds: CGRect
        let position: CGPoint
        let m: LoomTransform3D
        let anchor: CGPoint
        let z: CGFloat
        let flipped: Bool

        init?(_ l: LoomCALayer, _ time: CFTimeInterval) {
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

    private static func encloses(_ outer: LoomCALayer, _ inner: LoomCALayer) -> Bool {
        var l: LoomCALayer? = inner
        while let x = l {
            if x === outer { return true }
            l = x.superlayer
        }
        return false
    }

    private static func walk(_ rect: CGRect, _ layer: LoomCALayer, _ target: LoomCALayer, _ time: CFTimeInterval) -> CGRect? {
        var corners = (CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY))
        var l = layer
        while !encloses(l, target) {
            guard let step = Step(l, time), let parent = l.superlayer,
                  let a = step.up(corners.0), let b = step.up(corners.1), let c = step.up(corners.2), let d = step.up(corners.3) else { return nil }
            corners = (a, b, c, d)
            l = parent
        }
        var below: [LoomCALayer] = []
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

    package static func value(_ layer: LoomCALayer, _ key: String) -> Any? {
        switch key {
        case "position": return NSValue(point: position(layer))
        case "bounds": return NSValue(rect: bounds(layer))
        case "transform": return NSValue(caTransform3D: transform(layer))
        case "opacity": return NSNumber(value: opacity(layer))
        default: break
        }
        let model = layer.value(forKeyPath: key)
        if model is NSNumber { return NSNumber(value: Double(number(layer, key))) }
        if let model, CFGetTypeID(model as CFTypeRef) == LoomCGColor.typeID { return color(layer, key) }
        if model == nil, animatesColor(layer, key) { return nil }
        return (layer.presentation() ?? layer).value(forKeyPath: key)
    }

    package static func number(_ layer: LoomCALayer, _ keyPath: String, at time: CFTimeInterval? = nil) -> CGFloat {
        let model = (layer.value(forKeyPath: keyPath) as? NSNumber)?.doubleValue ?? 0
        let value = evaluate(layer, layer.animationKeys(), time, model, keyPath, decode: number, component: noComponent)
        return CGFloat(value ?? ((layer.presentation() ?? layer).value(forKeyPath: keyPath) as? NSNumber)?.doubleValue ?? model)
    }

    package static func color(_ layer: LoomCALayer, _ keyPath: String, at time: CFTimeInterval? = nil) -> LoomCGColor? {
        guard let raw = layer.value(forKeyPath: keyPath) else { return nil }
        guard let keys = layer.animationKeys(), !keys.isEmpty else { return cgColor(raw: raw) }
        guard let value = shownColor(layer, keys, keyPath, time) else { return cgColor(raw: (layer.presentation() ?? layer).value(forKeyPath: keyPath)) }
        return platformColor(value)
    }

    private static func shownColor(_ layer: LoomCALayer, _ keys: [String], _ keyPath: String, _ time: CFTimeInterval?) -> LoomColorValue? {
        guard let model = color(layer.value(forKeyPath: keyPath)) else { return nil }
        return evaluate(layer, keys, time, model, keyPath, decode: color, component: noComponent)
    }

    private static func animatesColor(_ layer: LoomCALayer, _ key: String) -> Bool {
        layer.animationKeys()?.contains { name in
            guard let a = layer.animation(forKey: name) as? LoomCABasicAnimation, path(a) == key, let v = a.fromValue ?? a.toValue else { return false }
            return CFGetTypeID(v as CFTypeRef) == LoomCGColor.typeID
        } ?? false
    }

    private static func cgColor(raw: Any?) -> LoomCGColor? {
        guard let raw, CFGetTypeID(raw as CFTypeRef) == LoomCGColor.typeID else { return nil }
        return (raw as! LoomCGColor)
    }

    private static func componentsOverAFlip(_ layer: LoomCALayer, _ keys: [String], _ keyPath: String, _ transform: CATransform3D) -> Bool {
        guard keys.contains(where: { layer.animation(forKey: $0).map { animatesComponent($0, keyPath) } ?? false }) else { return false }
        let model = LoomTransform3D(transform)
        var flips = false
        for key in keys {
            guard let a = layer.animation(forKey: key) else { continue }
            scan(a, keyPath, model, &flips)
        }
        return flips
    }

    private static func animatesComponent(_ a: LoomCAAnimation, _ keyPath: String) -> Bool {
        if let group = a as? LoomCAAnimationGroup { return group.animations?.contains { animatesComponent($0, keyPath) } ?? false }
        guard let path = path(a) else { return false }
        return path.hasPrefix(keyPath) && path.dropFirst(keyPath.count).first == "."
    }

    private static func scan(_ a: LoomCAAnimation, _ keyPath: String, _ model: LoomTransform3D, _ flips: inout Bool) {
        if let group = a as? LoomCAAnimationGroup {
            for child in group.animations ?? [] { scan(child, keyPath, model, &flips) }
            return
        }
        guard let property = a as? LoomCAPropertyAnimation, path(a) == keyPath else { return }
        let ends: [Any?]
        if let k = property as? LoomCAKeyframeAnimation { ends = k.values ?? [] }
        else if let b = property as? LoomCABasicAnimation { ends = [b.fromValue, b.toValue] }
        else { return }
        var first: Int?
        for end in ends {
            guard let d = LoomDecomposedTransform(matrix(end) ?? model) else { continue }
            let signs = (d.scale.x < 0 ? 1 : 0) | (d.scale.y < 0 ? 2 : 0) | (d.scale.z < 0 ? 4 : 0)
            if let first, first != signs { flips = true }
            if first == nil { first = signs }
        }
    }
}
