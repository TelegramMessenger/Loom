import Foundation
import LoomCore

struct LoomGlassStretch: Equatable {
    var scaleX: Double
    var scaleY: Double
    var tx: Double
    var ty: Double

    static let identity = LoomGlassStretch(scaleX: 1, scaleY: 1, tx: 0, ty: 0)
}

extension LoomGlassTouchPlan {
    static let barLiftDuration = 0.45

    static func barLift(height: Double) -> Double { 16 - 12 * min(1, max(0, (height - 44) / 116)) }

    static func barStretch(size: CGSize, start: CGPoint, point: CGPoint) -> LoomGlassStretch {
        let width = max(1, Double(size.width)), height = max(1, Double(size.height))
        let limit = 6000 + 18000 * min(1, max(0, (min(width, height) - 44) / 116))
        let lift = 1 + barLift(height: height) / max(width, height)
        func pull(_ start: Double, _ point: Double, _ side: Double) -> Double {
            let inside = abs(min(side, max(0, point)) - start)
            return (inside / 4 + abs(point - start) - inside) / limit
        }
        let x = pull(Double(start.x), Double(point.x), width), y = pull(Double(start.y), Double(point.y), height)
        return LoomGlassStretch(scaleX: lift + x - y, scaleY: lift - x + y, tx: (point.x < start.x ? -x : x) * width, ty: (point.y < start.y ? -y : y) * height)
    }

    static func barGlow(height: Double) -> MetalGlassPress {
        let p = min(1, max(0, (height - 44) / 116))
        var glow = MetalGlassPress(pressedScale: 1, glowLevel: 0.3 - 0.1 * p, bigGlowLevel: 1 - p)
        glow.glowBaseSize = 1.5 * height
        glow.glowIsWhite = true
        glow.dragGlowDistance = 50
        return glow
    }

    static func stretch(size: CGSize, tracking: Bool, delta: CGPoint, lift: Double = 4) -> LoomGlassStretch {
        let width = max(1, Double(size.width)), height = max(1, Double(size.height))
        let aspect = width / height
        guard tracking else { return .identity }
        let base = 1 + lift / (width < height ? height : width)
        let x = Double(delta.x) / aspect
        let y = Double(delta.y)
        let length = (x * x + y * y).squareRoot()
        guard length != 0 else { return LoomGlassStretch(scaleX: base, scaleY: base, tx: 0, ty: 0) }
        let nx = x / length, ny = y / length
        let k = -1 / ((length / height) / (5 * aspect) + 1) + 1
        let extra = (height + 16 / aspect) / height - 1
        let t = extra * k * aspect
        let scaleX: Double
        let scaleY: Double
        if abs(nx) > abs(ny) {
            let d = abs(nx) - abs(ny)
            scaleX = base * (1 + t * d)
            scaleY = base * (1 / (1 + t * d))
        } else {
            let d = abs(ny) - abs(nx)
            scaleX = base * (1 / (1 + t * d))
            scaleY = base * (1 + t * d)
        }
        return LoomGlassStretch(scaleX: scaleX, scaleY: scaleY, tx: nx * 24 * k, ty: ny * 24 * k)
    }
}
