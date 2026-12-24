import Foundation
import LoomCore
import LoomUI

enum P2Confetti {
    static let burstCount = 80
    static let confettiCount = 150
    static let maxCount = 6000
    static let defaultBurstPower: Float = 900
    static let maxPower: Float = 5000
    static let maxPalette = 8

    static func count(_ args: [Value], at index: Int, fallback: Int) -> Int {
        Int(max(1, min(args.clampedFloat(at: index, limit: 1e9) ?? Float(fallback), Float(maxCount))))
    }

    static func point(_ args: [Value], at index: Int) -> Float? {
        args.clampedFloat(at: index, limit: 1e9)
    }

    static func burstPower(_ args: [Value]) -> Float {
        max(0, min(args.clampedFloat(at: 3, limit: 1e9) ?? defaultBurstPower, maxPower))
    }

    static func burst(x: Float, y: Float, power: Float, random: () -> Float) -> (x: Float, y: Float, vx: Float, vy: Float) {
        let angle = -Float.pi / 2 + (random() - 0.5) * 1.8
        let speed = power * (0.45 + random() * 0.55)
        return (x, y, cos(angle) * speed, sin(angle) * speed)
    }

    static func confetti(width: Float, random: () -> Float) -> (x: Float, y: Float, vx: Float, vy: Float) {
        let x = random() * width
        let y = -10 - random() * 120
        let vx = (random() - 0.5) * 200
        let vy = 100 + random() * 200
        return (x, y, vx, vy)
    }

    static func palette(_ value: Value, theme: LoomTheme) -> [UInt32] {
        guard let list = value.asList else { return [] }
        return list.prefix(maxPalette).compactMap { item in
            guard let ref = ColorRef(item), let color = theme.colorOrNil(ref),
                  let rgb = LoomTheme.srgbComponents(color) else { return nil }
            func byte(_ c: Double) -> UInt32 { UInt32(max(0, min(255, (c * 255).rounded()))) }
            return byte(rgb[0]) << 16 | byte(rgb[1]) << 8 | byte(rgb[2])
        }
    }
}
