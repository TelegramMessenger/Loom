import Foundation
import LoomCore

public enum LoomGlassWaveMode: Float, Equatable {
    case plain = 0
    case glass = 1
    case flat = 2
}

public struct LoomGlassWaveSlot: Equatable {
    public let x: Int
    public let y: Int
    public let width: Int
    public let height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public enum LoomGlassWaveLayout {
    public static let sampleCount = 128
    public static let displacementAmount: Float = 32
    public static let style: [Float] = [0.35, 0.5, 0, 0, 0.55, 0.5, 0, 0, 1, 0, 1, 0.3]
    public static let rim: [Float] = [0.3, 1, 0.35, 0, 0.3, 1, 0.55, 0, 0.3, 1, 1, 0]
    public static let discRim: [Float] = [0.3, 1, 0.15, 0, 0.3, 1, 0.3, 0, 0.3, 1, 1, 0]
    public static let edge = 1
    public static let phases = 3
    public static let largestSide = 16384

    public static func uniforms(
        colors: [Float],
        size: CGSize,
        slot: LoomGlassWaveSlot,
        mode: LoomGlassWaveMode,
        dark: Bool,
        crests: Int,
        disc: Bool = false
    ) -> [Float] {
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

    public static func atlasLayout(_ sizes: [(width: Int, height: Int)]) -> (width: Int, height: Int, slots: [[LoomGlassWaveSlot]]) {
        let widest = (sizes.map(\.width).max() ?? 0) + 4 * edge
        var slots: [[LoomGlassWaveSlot]] = []
        var x = 0
        var y = 0
        var row = 0
        for _ in 0..<phases {
            var frame: [LoomGlassWaveSlot] = []
            for size in sizes {
                let width = size.width + 2 * edge
                let height = size.height + 2 * edge
                if x > 0, x + width > widest {
                    x = 0
                    y += row
                    row = 0
                }
                frame.append(LoomGlassWaveSlot(x: x + edge, y: y + edge, width: size.width, height: size.height))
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

    public static func slotRect(_ slot: LoomGlassWaveSlot, textureWidth: Int, textureHeight: Int) -> CGRect {
        let width = CGFloat(textureWidth)
        let height = CGFloat(textureHeight)
        return CGRect(
            x: CGFloat(slot.x) / width,
            y: CGFloat(slot.y) / height,
            width: CGFloat(slot.width) / width,
            height: CGFloat(slot.height) / height
        )
    }

    public static func sizesMatch(_ existing: [(width: Int, height: Int)], _ next: [(width: Int, height: Int)]) -> Bool {
        existing.elementsEqual(next) { $0 == $1 }
    }
}
