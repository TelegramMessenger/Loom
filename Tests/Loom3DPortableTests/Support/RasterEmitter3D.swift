@testable import Loom3D
import Foundation
import LoomSIMD

enum RasterSpriteBrush3D {
    static let decoded: [Float] = (0...255).map { SceneLight3D.linear(Float($0) / 255) }

    static func resolveLinear(_ a: SIMD4<UInt8>, _ b: SIMD4<UInt8>, _ c: SIMD4<UInt8>, _ d: SIMD4<UInt8>) -> SIMD4<UInt8> {
        if a == b && b == c && c == d { return a }
        let light = SpriteLight3D.shared
        let sum = light.decoded(a) + light.decoded(b) + light.decoded(c) + light.decoded(d)
        let alpha = (Int(a.w) + Int(b.w) + Int(c.w) + Int(d.w) + 2) / 4
        return light.encoded(sum * 0.25, alpha: UInt8(alpha))
    }

}

struct SpriteBlend3D {
    private let additive: Bool
    private let light: SpriteLight3D?

    init(additive: Bool, linear: Bool) {
        self.additive = additive
        light = linear ? .shared : nil
    }

    @inline(__always)
    func blend(_ source: F4, over target: SIMD4<UInt8>) -> SIMD4<UInt8> {
        let scale = additive ? 1 : 1 - source.w
        guard let light else { return (source * 255 + F4(whole: target) * scale + 0.5).bytes }
        let alpha = min(255, source.w * 255 + Float(target.w) * scale) + 0.5
        return light.encoded(source + light.decoded(target) * scale, alpha: UInt8(alpha))
    }
}

private extension SIMD4<Float> {
    @inline(__always)
    var bytes: SIMD4<UInt8> {
        let level = replacing(with: 255, where: self .> 255), near = level + 0x1p23
        let whole = near.replacing(with: near - 1, where: near - 0x1p23 .> level)
        return SIMD4<UInt8>(truncatingIfNeeded: SIMD4<UInt32>(whole.x.bitPattern, whole.y.bitPattern, whole.z.bitPattern, whole.w.bitPattern))
    }
}

final class SpriteLight3D: Sendable {
    static let shared = SpriteLight3D()

    private static let first = 0x3900

    private let levels: [Float]
    private let codes: [(code: UInt8, next: Float)]

    private init() {
        func code(_ light: Float) -> UInt8 { UInt8(min(1, SceneSprite3D.encoded(light)) * 255 + 0.5) }
        levels = RasterSpriteBrush3D.decoded
        codes = (Self.first..<0x3F80).map { place in
            let from = UInt32(place) << 16, start = code(Float(bitPattern: from))
            var low = from, high = from + 0xFFFF
            guard code(Float(bitPattern: high)) > start else { return (start, .infinity) }
            while high - low > 1 {
                let middle = (low + high) / 2
                if code(Float(bitPattern: middle)) > start { high = middle } else { low = middle }
            }
            return (start, Float(bitPattern: high))
        }
    }

    @inline(__always)
    func decoded(_ color: SIMD4<UInt8>) -> F4 { F4(levels[Int(color.x)], levels[Int(color.y)], levels[Int(color.z)], 0) }

    @inline(__always)
    func encoded(_ light: F4, alpha: UInt8) -> SIMD4<UInt8> { SIMD4(code(light.x), code(light.y), code(light.z), alpha) }

    @inline(__always)
    private func code(_ light: Float) -> UInt8 {
        let place = Int(light.bitPattern >> 16) - Self.first
        guard place >= 0 else { return 0 }
        guard place < codes.count else { return 255 }
        let (code, next) = codes[place]
        return light >= next ? code + 1 : code
    }
}
