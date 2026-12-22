import AppKit
import LoomCore
import LoomCoreAnimationCA
import LoomGeometry

enum LoomKeyframeGeometry {
    static let matrixKey = "loom.kf.matrix"
    static let maskKey = "loom.kf.maskRect"
    static let maskName = "loom.kf.mask"
    static let marker = "loom.kf.matrix"
    static let serialKey = "loom.kf.serial"
    static let startKey = "loom.kf.start"
    static let vertices = 12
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
        return frames.map { frame in
            let n = (frame.asList ?? []).map { CGFloat($0.asDouble ?? 0) }
            guard n.count == 4 else { return .zero }
            return CGRect(x: n[0], y: n[1], width: n[2], height: n[3]).standardized
        }
    }

    static func maskPaths(_ k: LoomKeyframes, layer l: CALayer) -> [CGPath]? {
        guard let rects = rects(k) else { return nil }
        let poses = matrices(k, model: l.transform).flatMap { $0.count == rects.count ? $0 : nil }
        let bounds = l.bounds
        let anchor = CGPoint(x: bounds.minX + l.anchorPoint.x * bounds.width, y: bounds.minY + l.anchorPoint.y * bounds.height)
        return rects.enumerated().map { index, rect in
            path(LoomKeyframeMaskGeometry.polygon(rect, bounds: bounds, anchor: anchor, transform: LoomTransform3D(poses?[index] ?? l.transform)), origin: bounds.origin)
        }
    }

    static func path(_ points: [CGPoint], origin: CGPoint) -> CGPath {
        let path = CGMutablePath()
        var padded = points.map { CGPoint(x: $0.x - origin.x, y: $0.y - origin.y) }
        if padded.isEmpty { padded = [.zero] }
        while padded.count < vertices { padded.append(padded[padded.count - 1]) }
        path.addLines(between: Array(padded.prefix(vertices)))
        path.closeSubpath()
        return path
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
        CATransform3D(LoomKeyframeMaskGeometry.conjugated(LoomTransform3D(m), scaleX: g.sx, scaleY: g.sy, pivot: g.pivot))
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
