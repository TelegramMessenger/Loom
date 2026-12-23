#if (DEBUG || LOOM_BENCH) && os(macOS)
import AppKit

final class GPUIProjection {
    let matrix: CATransform3D
    let base: CGAffineTransform

    init(_ matrix: CATransform3D, base: CGAffineTransform) {
        self.matrix = matrix
        self.base = base
    }
}

struct GPUIMirrorNode {
    let state: GPUILayerState
    var space: GPUIMirrorSpace
    var layer: CALayer { state.layer }
    var shown: CALayer { state.shown }
    var kind: GPUIMirrorKind { state.kind }
    var bounds: CGRect { state.geometry.bounds }
    var rect: CGRect { space.rect(bounds) }
    var radii: GPUIRadii {
        if kind == .material, #available(macOS 26.0, *), let glass = layer.delegate as? NSGlassEffectView {
            return space.radii(glass.cornerRadius, corners: .init(rawValue: 15), size: bounds.size)
        }
        return space.radii(state.cornerRadius, corners: state.maskedCorners, size: bounds.size,
                           continuousExpansion: state.isContinuous ? CALayer.loomContinuousCornerExpansion : nil)
    }
}

struct GPUIMirrorSpace {
    var local = CGAffineTransform.identity
    var surface = CGAffineTransform.identity
    var clip: CGRect
    var flipped = true
    var projection: GPUIProjection?

    var upright: CGAffineTransform {
        flipped ? local : CGAffineTransform(a: local.a, b: local.b, c: -local.c, d: -local.d, tx: local.tx, ty: local.ty)
    }

    var scale: CGFloat { abs(local.a) }

    static func isAligned(_ upright: CGAffineTransform) -> Bool {
        LoomProjectionMath.isAligned(LoomTransform(upright))
    }

    func rect(_ value: CGRect) -> CGRect {
        LoomProjectionMath.axisAlignedRect(LoomRect(value), local: LoomTransform(local)).cgRect
    }

    func radii(_ radius: CGFloat, corners: CACornerMask, size: CGSize, continuousExpansion: CGFloat? = nil) -> GPUIRadii {
        GPUIRadii(radius: radius, size: size, scale: scale, flipped: flipped,
                  minY: (corners.contains(.layerMinXMinYCorner), corners.contains(.layerMaxXMinYCorner)),
                  maxY: (corners.contains(.layerMinXMaxYCorner), corners.contains(.layerMaxXMaxYCorner)),
                  continuousExpansion: continuousExpansion)
    }

    func pushed() -> (transform: CGAffineTransform, space: GPUIMirrorSpace)? {
        let transform = upright
        guard abs(transform.a * transform.d - transform.b * transform.c) > 1e-9 else { return nil }
        var next = self
        next.local = CGAffineTransform(a: 1, b: 0, c: 0, d: flipped ? 1 : -1, tx: 0, ty: 0)
        next.surface = transform.concatenating(surface)
        next.clip = clip.applying(transform.inverted())
        return (transform, next)
    }

    func child(_ layer: GPUILayerGeometry, of parent: GPUILayerGeometry) -> (space: GPUIMirrorSpace, facesAway: Bool) {
        var next = self
        next.projection = nil
        let bounds = layer.bounds
        let anchor = layer.anchor
        let position = layer.position
        let flips = layer.isFlipped
        next.flipped = flipped != flips
        let transformLayer = layer.isTransformLayer
        let sublayersIdentity = parent.sublayerTransformIsIdentity
        let pivot = CGPoint(x: bounds.origin.x + anchor.x * bounds.size.width, y: bounds.origin.y + anchor.y * bounds.size.height)
        let plain = sublayersIdentity && projection == nil && !transformLayer
        if plain, layer.transformIsIdentity {
            let dx = position.x - pivot.x, dy = position.y - pivot.y
            if flips {
                let flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 2 * bounds.origin.y + bounds.size.height)
                next.local = flip.concatenating(CGAffineTransform(translationX: dx, y: dy)).concatenating(local)
            } else {
                next.local = local
                next.local.tx += dx * local.a + dy * local.c
                next.local.ty += dx * local.b + dy * local.d
            }
            return (next, false)
        }
        let transform = layer.transform
        let flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 2 * bounds.origin.y + bounds.size.height)
        if plain, CATransform3DIsAffine(transform) {
            var matrix = CGAffineTransform(a: transform.m11, b: transform.m12, c: transform.m21, d: transform.m22, tx: transform.m41, ty: transform.m42)
            matrix = CGAffineTransform(translationX: -pivot.x, y: -pivot.y).concatenating(matrix)
                .concatenating(CGAffineTransform(translationX: position.x, y: position.y))
            if flips { matrix = flip.concatenating(matrix) }
            next.local = matrix.concatenating(local)
            return (next, false)
        }
        var full = CATransform3DConcat(CATransform3DMakeTranslation(-pivot.x, -pivot.y, -layer.anchorZ), transform)
        full = CATransform3DConcat(full, CATransform3DMakeTranslation(position.x, position.y, layer.zPosition))
        if flips { full = CATransform3DConcat(CATransform3DMakeAffineTransform(flip), full) }
        if !sublayersIdentity {
            let area = parent.bounds
            let center = CGPoint(x: area.origin.x + parent.anchor.x * area.size.width, y: area.origin.y + parent.anchor.y * area.size.height)
            full = CATransform3DConcat(full, CATransform3DMakeTranslation(-center.x, -center.y, -parent.anchorZ))
            full = CATransform3DConcat(full, parent.sublayerTransform)
            full = CATransform3DConcat(full, CATransform3DMakeTranslation(center.x, center.y, parent.anchorZ))
        }
        if let projection { full = CATransform3DConcat(full, projection.matrix) }
        let base = projection?.base ?? local
        if transformLayer { next.projection = GPUIProjection(full, base: base) }
        next.local = Self.flattened(full, around: CGPoint(x: bounds.midX, y: bounds.midY)).concatenating(base)
        let facesAway = !layer.isDoubleSided && Self.facesAway(full)
        return (next, facesAway)
    }

    static func flattened(_ m: CATransform3D, around point: CGPoint) -> CGAffineTransform {
        LoomProjectionMath.flattened(LoomTransform3D(m), around: LoomPoint(point)).cgAffineTransform
    }

    static func facesAway(_ m: CATransform3D) -> Bool {
        LoomProjectionMath.facesAway(LoomTransform3D(m))
    }
}

private extension LoomTransform3D {
    init(_ value: CATransform3D) {
        self.init(m11: value.m11, m12: value.m12, m13: value.m13, m14: value.m14,
                  m21: value.m21, m22: value.m22, m23: value.m23, m24: value.m24,
                  m31: value.m31, m32: value.m32, m33: value.m33, m34: value.m34,
                  m41: value.m41, m42: value.m42, m43: value.m43, m44: value.m44)
    }
}
#endif
