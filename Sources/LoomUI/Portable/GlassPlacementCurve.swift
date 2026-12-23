import Foundation
import LoomCore

public enum LoomGlassPlacementCurve {
    public static func isGeometryPath(_ path: String) -> Bool {
        path == "position" || path.hasPrefix("position.") || path == "bounds" || path.hasPrefix("bounds.")
    }

    public static func springDuration(mass: Double, stiffness: Double) -> Double {
        2 * .pi * sqrt(mass / stiffness)
    }

    public static func remainingControlPoints(p1: CGPoint, p2: CGPoint, at time: Double) -> (c1: CGPoint, c2: CGPoint)? {
        guard time > 0 else { return nil }
        let end = CGPoint(x: 1, y: 1)
        func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
            CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
        func rightCurve(at t: CGFloat) -> (start: CGPoint, first: CGPoint, second: CGPoint) {
            let left = mix(.zero, p1, t)
            let middle = mix(p1, p2, t)
            let right = mix(p2, end, t)
            let first = mix(middle, right, t)
            return (mix(mix(left, middle, t), first, t), first, right)
        }
        var low: CGFloat = 0
        var high: CGFloat = 1
        for _ in 0..<24 {
            let t = (low + high) / 2
            if rightCurve(at: t).start.x < CGFloat(time) { low = t } else { high = t }
        }
        let (offset, c1, c2) = rightCurve(at: (low + high) / 2)
        let x = 1 - offset.x
        let y = 1 - offset.y
        guard x > 0, abs(y) > 0.000001 else { return nil }
        return (
            CGPoint(x: (c1.x - offset.x) / x, y: (c1.y - offset.y) / y),
            CGPoint(x: (c2.x - offset.x) / x, y: (c2.y - offset.y) / y)
        )
    }
}
