#if canImport(CoreGraphics)
import CoreGraphics
#else
import Foundation
#endif
import LoomGeometry

public struct LoomLayerHit: Sendable {
    public var point: CGPoint
    public var depth: CGFloat

    public init(point: CGPoint, depth: CGFloat) {
        self.point = point
        self.depth = depth
    }
}

public struct LoomLayerGeometry: Sendable {
    public var bounds: CGRect
    public var position: CGPoint
    public var zPosition: CGFloat
    public var anchorPoint: CGPoint
    public var anchorPointZ: CGFloat
    public var transform: LoomTransform3D
    public var sublayerTransform: LoomTransform3D
    public var isGeometryFlipped: Bool

    public init(
        bounds: CGRect = .zero, position: CGPoint = .zero, zPosition: CGFloat = 0,
        anchorPoint: CGPoint = CGPoint(x: 0.5, y: 0.5), anchorPointZ: CGFloat = 0,
        transform: LoomTransform3D = .identity, sublayerTransform: LoomTransform3D = .identity,
        isGeometryFlipped: Bool = false
    ) {
        self.bounds = bounds
        self.position = position
        self.zPosition = zPosition
        self.anchorPoint = anchorPoint
        self.anchorPointZ = anchorPointZ
        self.transform = transform
        self.sublayerTransform = sublayerTransform
        self.isGeometryFlipped = isGeometryFlipped
    }

    public var anchor: CGPoint {
        CGPoint(x: bounds.origin.x + anchorPoint.x * bounds.size.width, y: bounds.origin.y + anchorPoint.y * bounds.size.height)
    }

    public var localMatrix: LoomTransform3D {
        let a = anchor
        let placed: LoomTransform3D
        if transform.isIdentity {
            placed = LoomTransform3D(translationX: position.x - a.x, y: position.y - a.y, z: zPosition - anchorPointZ)
        } else {
            placed = transform
                .translatedBy(x: -a.x, y: -a.y, z: -anchorPointZ)
                .concatenating(LoomTransform3D(translationX: position.x, y: position.y, z: zPosition))
        }
        guard isGeometryFlipped else { return placed }
        var flip = LoomTransform3D(scaleX: 1, y: -1, z: 1)
        flip.m42 = bounds.minY + bounds.maxY
        return flip.concatenating(placed)
    }

    public var sublayerMatrix: LoomTransform3D? {
        if sublayerTransform.isIdentity { return nil }
        let a = anchor
        return sublayerTransform
            .translatedBy(x: -a.x, y: -a.y, z: -anchorPointZ)
            .concatenating(LoomTransform3D(translationX: a.x, y: a.y, z: anchorPointZ))
    }

    public func matrix(under superlayer: LoomLayerGeometry?) -> LoomTransform3D {
        guard let outer = superlayer?.sublayerMatrix else { return localMatrix }
        return localMatrix.concatenating(outer)
    }

    public var frame: CGRect {
        get {
            LoomLayerGeometry.frame(position: position, size: bounds.size, anchor: anchorPoint, anchorZ: anchorPointZ, transform: transform)
        }
        set {
            let target = newValue.standardized
            let width = target.size.width, height = target.size.height
            var offset = CGPoint.zero
            if transform.isAffine {
                var a = transform.m11, b = transform.m12, c = transform.m21, d = transform.m22
                let determinant = a * d - b * c
                if determinant != 0, determinant.isFinite {
                    (a, b, c, d) = (d / determinant, -b / determinant, -c / determinant, a / determinant)
                }
                bounds.size = CGSize(width: abs(width * a + height * c), height: abs(width * b + height * d))
                offset = CGPoint(x: transform.m41, y: transform.m42)
            } else {
                bounds.size = CGSize(width: abs(width), height: abs(height))
            }
            position = CGPoint(
                x: target.origin.x + anchorPoint.x * width - offset.x,
                y: target.origin.y + anchorPoint.y * height - offset.y
            )
        }
    }

    package static func frame(position: CGPoint, size: CGSize, anchor: CGPoint, anchorZ: CGFloat, transform m: LoomTransform3D) -> CGRect {
        let origin = CGPoint(x: -anchor.x * size.width, y: -anchor.y * size.height)
        if m == .identity { return CGRect(x: position.x + origin.x, y: position.y + origin.y, width: size.width, height: size.height) }
        var minX = CGFloat.infinity, minY = CGFloat.infinity, maxX = -CGFloat.infinity, maxY = -CGFloat.infinity
        for corner in 0..<4 {
            let x = origin.x + (corner & 1 == 0 ? 0 : size.width), y = origin.y + (corner & 2 == 0 ? 0 : size.height), z = -anchorZ
            let w = x * m.m14 + y * m.m24 + z * m.m34 + m.m44
            guard w > 0 else { return .null }
            let px = (x * m.m11 + y * m.m21 + z * m.m31 + m.m41) / w, py = (x * m.m12 + y * m.m22 + z * m.m32 + m.m42) / w
            minX = min(minX, px); maxX = max(maxX, px); minY = min(minY, py); maxY = max(maxY, py)
        }
        return CGRect(x: position.x + minX, y: position.y + minY, width: maxX - minX, height: maxY - minY)
    }

    public func contains(_ point: CGPoint) -> Bool {
        point.x >= bounds.minX && point.x < bounds.maxX && point.y >= bounds.minY && point.y < bounds.maxY
    }

    public func hit(_ point: CGPoint, under superlayer: LoomLayerGeometry?, isDoubleSided: Bool) -> LoomLayerHit? {
        let m = matrix(under: superlayer)
        let determinant = m.determinant
        guard determinant != 0, determinant.isFinite else { return nil }
        if !isDoubleSided && !(m.inverted().m33 > 0) { return nil }
        guard let local = LoomLayerGeometry.unproject(point, by: m),
              local.x * m.m14 + local.y * m.m24 + m.m44 > 0 else { return nil }
        return LoomLayerHit(point: local, depth: LoomLayerGeometry.depth(of: local, by: m))
    }

    public static func takesHit(at depth: CGFloat, over nearest: CGFloat) -> Bool {
        depth >= nearest - 1e-5
    }

    public static func convert(_ point: CGPoint, by m: LoomTransform3D) -> CGPoint {
        let w = point.x * m.m14 + point.y * m.m24 + m.m44
        return CGPoint(x: (point.x * m.m11 + point.y * m.m21 + m.m41) / w, y: (point.x * m.m12 + point.y * m.m22 + m.m42) / w)
    }

    public static func convert(_ point: CGPoint, inverseOf m: LoomTransform3D) -> CGPoint {
        unproject(point, by: m) ?? convert(point, by: m)
    }

    public static func depth(of point: CGPoint, by m: LoomTransform3D) -> CGFloat {
        (point.x * m.m13 + point.y * m.m23 + m.m43) / (point.x * m.m14 + point.y * m.m24 + m.m44)
    }

    private static func unproject(_ point: CGPoint, by m: LoomTransform3D) -> CGPoint? {
        let c11 = m.m22 * m.m44 - m.m24 * m.m42
        let c12 = m.m24 * m.m41 - m.m21 * m.m44
        let c13 = m.m21 * m.m42 - m.m22 * m.m41
        let determinant = m.m11 * c11 + m.m12 * c12 + m.m14 * c13
        guard determinant != 0, determinant.isFinite else { return nil }
        let c21 = m.m14 * m.m42 - m.m12 * m.m44
        let c22 = m.m11 * m.m44 - m.m14 * m.m41
        let c23 = m.m12 * m.m41 - m.m11 * m.m42
        let c31 = m.m12 * m.m24 - m.m14 * m.m22
        let c32 = m.m14 * m.m21 - m.m11 * m.m24
        let c33 = m.m11 * m.m22 - m.m12 * m.m21
        let x = point.x * c11 + point.y * c12 + c13
        let y = point.x * c21 + point.y * c22 + c23
        let w = point.x * c31 + point.y * c32 + c33
        return CGPoint(x: x / w, y: y / w)
    }
}
