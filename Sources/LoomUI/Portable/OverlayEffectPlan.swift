import Foundation
import LoomCore

struct OverlayEffectPlan: Equatable {
    struct Flight: Equatable {
        let from: CGPoint
        let to: CGPoint
        let elevation: CGFloat
        let scale: Double
    }

    let frame: CGRect
    let duration: Double
    let flight: Flight?

    private init?(size: CGSize, center: CGPoint, duration: Double, flight: Flight? = nil) {
        guard size.width > 0, size.height > 0 else { return nil }
        frame = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
        self.duration = duration
        self.flight = flight
    }

    static func play(at target: CGRect, _ options: LoomOverlayOptions, rightToLeft: Bool) -> OverlayEffectPlan? {
        OverlayEffectPlan(size: options.size(fallback: target.size), center: options.center(in: target, rightToLeft: rightToLeft), duration: options.duration(fallback: 3))
    }

    static func fly(from start: CGRect, to target: CGRect, _ options: LoomOverlayOptions) -> OverlayEffectPlan? {
        let duration = options.duration(fallback: 0.2), end = CGPoint(x: target.midX, y: target.midY)
        guard duration > 0 else { return nil }
        return OverlayEffectPlan(size: options.size(fallback: target.size), center: end, duration: duration,
                                 flight: Flight(from: CGPoint(x: start.midX, y: start.midY), to: end, elevation: options.elevation, scale: options.scale))
    }

    static func limit(for trust: LoomTrust) -> Int { trust == .app ? 64 : 8 }
}
