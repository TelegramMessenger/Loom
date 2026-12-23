import AppKit
import LoomCore
import LoomCoreAnimation
import LoomGeometry

enum LoomKeyframeGeometry {
    static let matrixKey = "loom.kf.matrix"
    static let maskKey = "loom.kf.maskRect"
    static let maskName = "loom.kf.mask"
    static let marker = "loom.kf.matrix"
    static let serialKey = "loom.kf.serial"
    static let startKey = "loom.kf.start"
    static var serial = 0

    static func foldsOffset(_ k: LoomKeyframes, _ track: String) -> Bool {
        guard track == "x" || track == "y", let frames = k.lists["matrix"] else { return false }
        return k.values[track]?.count == frames.count
    }

    static func matrices(_ k: LoomKeyframes, model: CATransform3D) -> [CATransform3D]? {
        guard let frames = k.lists["matrix"], frames.count >= 2 else { return nil }
        let xs = foldsOffset(k, "x") ? k.values["x"] : nil
        let ys = foldsOffset(k, "y") ? k.values["y"] : nil
        return frames.enumerated().map { index, frame in
            var t = CATransform3DConcat(LoomSurfaceValues.matrix(frame) ?? CATransform3DIdentity, model)
            let dx = CGFloat(xs?[index] ?? 0), dy = CGFloat(ys?[index] ?? 0)
            if dx != 0 || dy != 0 { t = CATransform3DConcat(t, CATransform3DMakeTranslation(dx, dy, 0)) }
            return t
        }
    }

    static func rects(_ k: LoomKeyframes) -> [CGRect]? {
        guard let frames = k.lists["maskRect"], frames.count >= 2 else { return nil }
        return LoomKeyframeMaskGeometry.rects(frames.map { (frame) in (frame.asList ?? []).map { CGFloat($0.asDouble ?? 0) } }).map { $0.cgRect }
    }

    static func maskPaths(_ k: LoomKeyframes, layer l: CALayer) -> [CGPath]? {
        guard let rects = rects(k) else { return nil }
        let poses = matrices(k, model: l.transform).flatMap { $0.count == rects.count ? $0 : nil }
        let bounds = l.bounds
        let anchor = CGPoint(x: bounds.minX + l.anchorPoint.x * bounds.width, y: bounds.minY + l.anchorPoint.y * bounds.height)
        return rects.enumerated().map { index, rect in
            path(polygon(rect, bounds: bounds, anchor: anchor, transform: poses?[index] ?? l.transform), origin: bounds.origin)
        }
    }

    static func path(_ points: [CGPoint], origin: CGPoint) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: LoomKeyframeMaskGeometry.padded(points.map { LoomPoint(x: $0.x - origin.x, y: $0.y - origin.y) }).map { $0.cgPoint })
        path.closeSubpath()
        return path
    }

    static func polygon(_ rect: CGRect, bounds: CGRect, anchor a: CGPoint, transform t: CATransform3D) -> [CGPoint] {
        let shift = CGPoint(x: a.x - bounds.minX, y: a.y - bounds.minY)
        func forward(_ q: CGPoint) -> CGPoint? {
            let x = q.x - a.x, y = q.y - a.y
            let w = x * t.m14 + y * t.m24 + t.m44
            guard w > 1e-6 else { return nil }
            return CGPoint(x: shift.x + (x * t.m11 + y * t.m21 + t.m41) / w, y: shift.y + (x * t.m12 + y * t.m22 + t.m42) / w)
        }
        let m = [[t.m11, t.m12, t.m14], [t.m21, t.m22, t.m24], [t.m41, t.m42, t.m44]]
        let c00 = m[1][1] * m[2][2] - m[1][2] * m[2][1], c01 = m[1][2] * m[2][0] - m[1][0] * m[2][2], c02 = m[1][0] * m[2][1] - m[1][1] * m[2][0]
        let det = m[0][0] * c00 + m[0][1] * c01 + m[0][2] * c02
        guard abs(det) > 1e-12 else { return [] }
        let inv = [
            [c00 / det, (m[0][2] * m[2][1] - m[0][1] * m[2][2]) / det, (m[0][1] * m[1][2] - m[0][2] * m[1][1]) / det],
            [c01 / det, (m[0][0] * m[2][2] - m[0][2] * m[2][0]) / det, (m[0][2] * m[1][0] - m[0][0] * m[1][2]) / det],
            [c02 / det, (m[0][1] * m[2][0] - m[0][0] * m[2][1]) / det, (m[0][0] * m[1][1] - m[0][1] * m[1][0]) / det],
        ]
        func backward(_ p: CGPoint) -> CGPoint {
            let x = p.x - shift.x, y = p.y - shift.y
            let X = x * inv[0][0] + y * inv[1][0] + inv[2][0]
            let Y = x * inv[0][1] + y * inv[1][1] + inv[2][1]
            let W = x * inv[0][2] + y * inv[1][2] + inv[2][2]
            guard abs(W) > 1e-9 else { return a }
            return CGPoint(x: a.x + X / W, y: a.y + Y / W)
        }
        var quad: [CGPoint] = []
        for grow in [max(bounds.width, bounds.height), 0] {
            let b = bounds.insetBy(dx: -grow, dy: -grow)
            let corners = [CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.minY), CGPoint(x: b.maxX, y: b.maxY), CGPoint(x: b.minX, y: b.maxY)].compactMap(forward)
            if corners.count == 4 {
                quad = corners
                break
            }
        }
        guard !quad.isEmpty else { return [] }
        return LoomKeyframeMaskGeometry.clip(quad.map { LoomPoint($0) }, to: LoomRect(rect)).map { backward($0.cgPoint) }
    }

    static func mask(of layer: CALayer?) -> CAShapeLayer? {
        var link = layer?.mask
        while let current = link {
            if current.name == maskName { return current as? CAShapeLayer }
            link = current.mask
        }
        return nil
    }

    static func attach(_ mask: CAShapeLayer, to layer: CALayer) {
        guard Self.mask(of: layer) !== mask else { return }
        var host = layer
        while let next = host.mask { host = next }
        host.mask = mask
    }

    @discardableResult
    static func detachMask(from layer: CALayer?) -> CAShapeLayer? {
        var host = layer
        while let current = host, let next = current.mask {
            if next.name == maskName {
                current.mask = next.mask
                next.mask = nil
                return next as? CAShapeLayer
            }
            host = next
        }
        return nil
    }

    static func install(_ paths: [CGPath], on l: CALayer, animation: CAAnimation) {
        let mask = mask(of: l) ?? CAShapeLayer()
        mask.name = maskName
        mask.fillColor = CGColor(gray: 0, alpha: 1)
        mask.frame = l.bounds
        mask.path = paths.last
        serial += 1
        mask.setValue(serial, forKey: serialKey)
        mask.setValue(CACurrentMediaTime(), forKey: startKey)
        attach(mask, to: l)
        mask.add(animation, forKey: maskKey)
    }

    static func conjugated(_ m: CATransform3D, _ g: LoomNativeFollow.Geometry) -> CATransform3D {
        let sx = g.sx == 0 ? 1 : g.sx, sy = g.sy == 0 ? 1 : g.sy
        let space = CATransform3DConcat(CATransform3DConcat(CATransform3DMakeScale(1 / sx, 1 / sy, 1), m), CATransform3DMakeScale(sx, sy, 1))
        var t = CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-g.pivot.x, -g.pivot.y, 0), space), CATransform3DMakeTranslation(g.pivot.x, g.pivot.y, 0))
        t.m13 = 0
        t.m23 = 0
        t.m33 = 1
        t.m43 = 0
        return t
    }

    static func mirror(_ keyframes: CAKeyframeAnimation, source: CALayer, geometry g: LoomNativeFollow.Geometry) -> [(String, CAAnimation)] {
        guard let raw = keyframes.values else { return [] }
        let values = raw.compactMap { ($0 as? NSValue)?.caTransform3DValue }
        guard values.count == raw.count, !values.isEmpty else { return [] }
        let inverse = CATransform3DInvert(source.transform)
        keyframes.values = values.map { NSValue(caTransform3D: conjugated(CATransform3DConcat(inverse, $0), g)) }
        keyframes.isAdditive = true
        return [("", keyframes)]
    }
}

extension LoomView {
    func syncKeyframeMask(_ view: NSView, _ e: Element, detached: CAShapeLayer?) {
        guard let source = e.renderObject as? LoomLayer, let sourceMask = LoomKeyframeGeometry.mask(of: source),
              source.keyframes?.lists["maskRect"] != nil, let layer = view.layer else { return }
        let serial = sourceMask.value(forKey: LoomKeyframeGeometry.serialKey) as? Int
        if let detached, detached.value(forKey: LoomKeyframeGeometry.serialKey) as? Int == serial, detached.bounds.size == layer.bounds.size {
            LoomKeyframeGeometry.attach(detached, to: layer)
            return
        }
        let mask = detached ?? CAShapeLayer()
        mask.removeAllAnimations()
        mask.name = LoomKeyframeGeometry.maskName
        mask.fillColor = CGColor(gray: 0, alpha: 1)
        mask.frame = layer.bounds
        mask.setValue(serial, forKey: LoomKeyframeGeometry.serialKey)
        var flip = CGAffineTransform.identity
        if view.isFlipped != isFlipped { flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: layer.bounds.height) }
        func placed(_ path: CGPath?) -> CGPath? { path.flatMap { $0.copy(using: &flip) } }
        mask.path = placed(sourceMask.path)
        if let animation = sourceMask.animation(forKey: LoomKeyframeGeometry.maskKey)?.copy() as? CAKeyframeAnimation {
            animation.values = animation.values?.compactMap { value in CFGetTypeID(value as CFTypeRef) == CGPath.typeID ? placed(value as! CGPath) : nil }
            animation.delegate = nil
            if animation.beginTime != 0 {
                animation.beginTime = mask.convertTime(sourceMask.convertTime(animation.beginTime, to: nil), from: nil)
            } else if let start = sourceMask.value(forKey: LoomKeyframeGeometry.startKey) as? CFTimeInterval {
                animation.beginTime = mask.convertTime(start, from: nil)
                animation.fillMode = .backwards
            }
            mask.add(animation, forKey: LoomKeyframeGeometry.maskKey)
        }
        LoomKeyframeGeometry.attach(mask, to: layer)
    }
}
