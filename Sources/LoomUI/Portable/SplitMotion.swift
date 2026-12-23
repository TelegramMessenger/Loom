import Foundation
import LoomCore

struct LoomSplitBezier {
    let ax, bx, cx, ay, by, cy: Float

    init(_ p1x: Float, _ p1y: Float, _ p2x: Float, _ p2y: Float) {
        cx = 3 * p1x
        bx = 3 * (p2x - p1x) - cx
        ax = 1 - cx - bx
        cy = 3 * p1y
        by = 3 * (p2y - p1y) - cy
        ay = 1 - cy - by
    }

    func sampleX(_ t: Float) -> Float { ((ax * t + bx) * t + cx) * t }
    func sampleY(_ t: Float) -> Float { ((ay * t + by) * t + cy) * t }
    func derivativeX(_ t: Float) -> Float { (3 * ax * t + 2 * bx) * t + cx }

    func solveX(_ x: Float, _ epsilon: Float) -> Float {
        var t2 = x
        for _ in 0 ..< 8 {
            t2 = x
            let x2 = sampleX(t2) - x
            if abs(x2) < epsilon { return t2 }
            let d2 = derivativeX(t2)
            if abs(d2) < 1e-6 { break }
            t2 = t2 - x2 / d2
        }
        var t0: Float = 0
        var t1: Float = 1
        t2 = x
        if t2 < t0 { return t0 }
        if t2 > t1 { return t1 }
        while t0 < t1 {
            let x2 = sampleX(t2)
            if abs(x2 - x) < epsilon { return t2 }
            if x > x2 { t0 = t2 } else { t1 = t2 }
            t2 = (t1 - t0) * 0.5 + t0
        }
        return t2
    }

    func solve(_ x: Float, duration: Float) -> Float { sampleY(solveX(x, 1 / (1000 * duration))) }

    init(_ metrics: LoomRecord, _ name: String) {
        guard let curve = metrics[name]?.asList, curve.count == 4,
              let x = curve[0].asFiniteDouble, let y = curve[1].asFiniteDouble,
              let u = curve[2].asFiniteDouble, let v = curve[3].asFiniteDouble else {
            preconditionFailure("Invalid split motion curve \(name)")
        }
        self.init(Float(x), Float(y), Float(u), Float(v))
    }
}

final class LoomSplitTween {
    let from: CGFloat
    let to: CGFloat
    let duration: Double
    let start: TimeInterval
    let curve: LoomSplitBezier
    let update: (CGFloat) -> Void
    let completion: () -> Void
    var completed = false

    init(duration: Double, from: CGFloat, to: CGFloat, curve: LoomSplitBezier, start: TimeInterval, update: @escaping (CGFloat) -> Void, completion: @escaping () -> Void) {
        self.duration = duration
        self.from = from
        self.to = to
        self.curve = curve
        self.start = start
        self.update = update
        self.completion = completion
        update(from)
    }

    func step(_ now: TimeInterval) {
        guard !completed else { return }
        let t = max(0, min(1, min(now - start, duration) / duration))
        let solved = curve.solve(Float(t), duration: Float(duration))
        update(from * CGFloat(1 - solved) + to * CGFloat(solved))
        if abs(t - 1) < Double.ulpOfOne {
            completed = true
            completion()
        }
    }
}
