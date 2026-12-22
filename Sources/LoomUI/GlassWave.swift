import Foundation
import LoomCore
import LoomGeometry

enum LoomGlassWaveDrawing {
    static let sampleCount = 128
    static let displacementAmount: Float = 32
    static let style: [Float] = [0.35, 0.5, 0, 0, 0.55, 0.5, 0, 0, 1, 0, 1, 0.3]
    static let rim: [Float] = [0.3, 1, 0.35, 0, 0.3, 1, 0.55, 0, 0.3, 1, 1, 0]
    static let discRim: [Float] = [0.3, 1, 0.15, 0, 0.3, 1, 0.3, 0, 0.3, 1, 1, 0]

    struct Slot {
        let x: Int
        let y: Int
        let width: Int
        let height: Int
    }

    static func uniforms(colors: [Float], size: CGSize, slot: Slot, mode: LoomGlassWaveMode, dark: Bool, crests: Int, disc: Bool = false) -> [Float] {
        let surface: [Float] = disc ? style.dropLast() + [dark ? 0.82 : 0.685] : style
        let parameters: [Float] = [
            Float(size.width), Float(size.height), Float(slot.width), Float(slot.height),
            Float(size.width * 2), Float(size.width / CGFloat(sampleCount - 1)), disc && mode != .glass ? 0 : 0.07, Float(LoomGlassWaveSpec.shadowBlur),
            Float(LoomGlassWaveSpec.shadowDrop), dark ? 0.45 : 1, Float(LoomGlassWaveSpec.rimWidth), 20,
            10, displacementAmount, mode.rawValue, Float(3 - crests),
            Float(slot.x), Float(slot.y), disc ? 1 : 0, 0,
        ]
        return colors + surface + (disc ? discRim : rim) + parameters
    }
}

enum LoomGlassWaveAtlasLayout {
    static let edge = 1
    static let phases = 3
    static let largestSide = 16384

    static func layout(_ sizes: [(width: Int, height: Int)]) -> (width: Int, height: Int, slots: [[LoomGlassWaveDrawing.Slot]]) {
        let widest = (sizes.map(\.width).max() ?? 0) + 4 * edge
        var slots: [[LoomGlassWaveDrawing.Slot]] = []
        var x = 0, y = 0, row = 0
        for _ in 0 ..< phases {
            var frame: [LoomGlassWaveDrawing.Slot] = []
            for size in sizes {
                let width = size.width + 2 * edge, height = size.height + 2 * edge
                if x > 0, x + width > widest {
                    x = 0
                    y += row
                    row = 0
                }
                frame.append(.init(x: x + edge, y: y + edge, width: size.width, height: size.height))
                x += width
                row = max(row, height)
            }
            slots.append(frame)
            x = 0
            y += row
            row = 0
        }
        return (widest, y, slots)
    }

    static func fits(width: Int, height: Int) -> Bool {
        width <= largestSide && height <= largestSide
    }

    static func nextPhase(_ phase: Int) -> Int {
        (phase + 1) % phases
    }

    static func rect(_ slot: LoomGlassWaveDrawing.Slot, textureWidth: Int, textureHeight: Int) -> CGRect {
        let width = CGFloat(textureWidth), height = CGFloat(textureHeight)
        return CGRect(x: CGFloat(slot.x) / width, y: CGFloat(slot.y) / height, width: CGFloat(slot.width) / width, height: CGFloat(slot.height) / height)
    }
}

enum LoomGlassWaveMaskLayout {
    static func radius(rest: CGFloat, width: CGFloat) -> CGFloat {
        min(rest, width) / 2
    }

    static func barFrame(size: CGSize) -> CGRect {
        CGRect(origin: .zero, size: size)
    }

    static func overflowFrame(size: CGSize, rest: CGFloat) -> CGRect {
        CGRect(x: 0, y: rest, width: size.width, height: max(0, size.height - rest))
    }

    static func overflowLocations(edgeInset: CGFloat) -> [Double] {
        let edge = Double(edgeInset)
        return [0, edge * 0.5, edge, 1 - edge, 1 - edge * 0.5, 1]
    }
}

enum LoomGlassWavePlayback {
    static let colorDuration = 0.3
    static let maxStep: Double = 0.05
    static let fallbackStep: Double = 1 / 60

    static func clampedStep(_ seconds: Double) -> Double {
        seconds > 0 ? min(maxStep, seconds) : fallbackStep
    }

    static func mode(flat: Bool, hasBackdrop: Bool) -> LoomGlassWaveMode {
        flat ? .flat : hasBackdrop ? .glass : .plain
    }

    static func animates(flat: Bool, reducesMotion: Bool, discSettled: Bool?, animated: Bool, active: Bool) -> Bool {
        guard !flat, !reducesMotion else { return false }
        return discSettled.map { !$0 } ?? (animated && active)
    }

    static func fadeAmount(elapsed: Double) -> Float {
        Float(min(1, elapsed / colorDuration))
    }

    static func faded(from: [Float], target: [Float], elapsed: Double) -> [Float] {
        let k = fadeAmount(elapsed: elapsed)
        return zip(from, target).map { $0 + ($1 - $0) * k }
    }

    static func pixelSize(point: CGFloat, scale: CGFloat) -> Int {
        Int(ceil(point * scale))
    }

    static func fitsSurface(width: Int, height: Int) -> Bool {
        width <= 8192 && height <= 8192
    }

    static func components(_ parts: [CGFloat]) -> [Float] {
        switch parts.count {
        case 4...: return parts.prefix(4).map { Float($0) }
        case 2: return [Float(parts[0]), Float(parts[0]), Float(parts[0]), Float(parts[1])]
        default: return [0, 0, 0, 0]
        }
    }
}
