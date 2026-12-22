import Foundation

public enum LoomKeyframeMaskGeometry {
    public static func polygon(_ rect: CGRect, bounds: CGRect, anchor a: CGPoint, transform t: LoomTransform3D) -> [CGPoint] {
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
        return clip(quad, to: rect).map(backward)
    }

    public static func clip(_ polygon: [CGPoint], to r: CGRect) -> [CGPoint] {
        var out = polygon
        let edges: [(CGPoint) -> CGFloat] = [{ $0.x - r.minX }, { r.maxX - $0.x }, { $0.y - r.minY }, { r.maxY - $0.y }]
        for inside in edges {
            guard !out.isEmpty else { break }
            let input = out
            out = []
            for (index, current) in input.enumerated() {
                let previous = input[(index + input.count - 1) % input.count]
                let dc = inside(current), dp = inside(previous)
                if dc >= 0 {
                    if dp < 0 { out.append(cross(previous, current, dp, dc)) }
                    out.append(current)
                } else if dp >= 0 {
                    out.append(cross(previous, current, dp, dc))
                }
            }
        }
        return out
    }

    private static func cross(_ a: CGPoint, _ b: CGPoint, _ da: CGFloat, _ db: CGFloat) -> CGPoint {
        let f = da / (da - db)
        return CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
    }

    public static func conjugated(_ m: LoomTransform3D, scaleX sx: CGFloat, scaleY sy: CGFloat, pivot: CGPoint) -> LoomTransform3D {
        let x = sx == 0 ? 1 : sx, y = sy == 0 ? 1 : sy
        let space = LoomTransform3D.identity.scaledBy(x: 1 / x, y: 1 / y, z: 1)
            .concatenating(m)
            .concatenating(LoomTransform3D.identity.scaledBy(x: x, y: y, z: 1))
        var t = LoomTransform3D.identity.translatedBy(x: -pivot.x, y: -pivot.y, z: 0)
            .concatenating(space)
            .concatenating(LoomTransform3D.identity.translatedBy(x: pivot.x, y: pivot.y, z: 0))
        t.m13 = 0
        t.m23 = 0
        t.m33 = 1
        t.m43 = 0
        return t
    }
}
