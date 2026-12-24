import Foundation
import LoomSIMD

final class RasterGlyph3D {
    static let width = 40, height = 64

    private struct Level {
        let width, height: Int
        let pixels: [UInt8]

        func reduced() -> Level {
            let w = max(1, width / 2), h = max(1, height / 2)
            var next = [UInt8](repeating: 0, count: w * h)
            for y in 0..<h {
                for x in 0..<w {
                    let i = y * 2 * width + x * 2, j = i + min(width - 1, 1)
                    let down = height > 1 ? width : 0
                    let sum = Int(pixels[i]) + Int(pixels[j]) + Int(pixels[i + down]) + Int(pixels[j + down])
                    next[y * w + x] = UInt8((sum + 2) / 4)
                }
            }
            return Level(width: w, height: h, pixels: next)
        }

        func sample(_ uv: SIMD2<Float>) -> Float {
            let x = (uv.x * Float(width) - 0.5).clamped(0...Float(width - 1))
            let y = (uv.y * Float(height) - 0.5).clamped(0...Float(height - 1))
            let i = Int(x), j = Int(y), right = min(i + 1, width - 1)
            let top = j * width, bottom = min(j + 1, height - 1) * width
            let dx = x - Float(i), dy = y - Float(j)
            let a = Float(pixels[top + i]) * (1 - dx) + Float(pixels[top + right]) * dx
            let b = Float(pixels[bottom + i]) * (1 - dx) + Float(pixels[bottom + right]) * dx
            return (a * (1 - dy) + b * dy) / 255
        }
    }

    private let levels: [Level]
    let bytes: Int

    convenience init?(_ code: Int, weight: Int, codes: GlyphCodes3D, mask: SceneGlyph3D) {
        let index = code - GlyphCodes3D.firstExtended
        let scalar = index < 0 ? UInt32(code) : codes.scalars.indices.contains(index) ? codes.scalars[index] : 0
        let w = Self.width, h = Self.height
        guard scalar > 32, let character = UnicodeScalar(scalar),
              let pixels = mask(String(character), w, h, weight > 0), pixels.count == w * h, pixels.contains(where: { $0 != 0 }) else { return nil }
        var image = pixels
        if weight == 2 {
            for y in 0..<h {
                for x in 1..<w {
                    let i = y * w + x
                    image[i] = max(pixels[i - 1], pixels[i])
                }
            }
        }
        self.init(image)
    }

    init?(_ image: [UInt8]?) {
        guard let image, image.count == Self.width * Self.height else { return nil }
        var level = Level(width: Self.width, height: Self.height, pixels: image)
        var levels = [level]
        while level.width > 1 || level.height > 1 {
            level = level.reduced()
            levels.append(level)
        }
        self.levels = levels
        bytes = levels.reduce(0) { $0 + $1.pixels.capacity }
    }

    func ink(_ uv: SIMD2<Float>, _ dx: SIMD2<Float>, _ dy: SIMD2<Float>) -> Float {
        guard uv.x.isFinite, uv.y.isFinite else { return 0 }
        let size = SIMD2(Float(Self.width), Float(Self.height))
        let x = dx * size, y = dy * size, xx = (x * x).sum(), yy = (y * y).sum()
        guard xx.isFinite, yy.isFinite else { return 0 }
        let texels = max(xx, yy).squareRoot(), minor = max(1, min(xx, yy).squareRoot())
        let taps = max(1, Int(min(4, texels / minor).rounded()))
        let lod = min(Float(levels.count - 1), log2(max(minor, texels / Float(taps))))
        let level = Int(lod), part = lod - Float(level)
        func filtered(_ at: SIMD2<Float>) -> Float {
            let a = levels[level].sample(at)
            return part > 0 ? a + (levels[level + 1].sample(at) - a) * part : a
        }
        var a: Float = 0
        if taps == 1 {
            a = filtered(uv)
        } else {
            let axis = xx > yy ? dx : dy
            for i in 0..<taps {
                a += filtered(uv + axis * ((Float(i) + 0.5) / Float(taps) - 0.5))
            }
            a /= Float(taps)
        }
        let sharp = min(1, max(0, (a - 0.45) * 1.6 / min(1, max(texels, 0.04)) + 0.5))
        return sharp + (min(1, a * 1.25) - sharp) * min(1, max(0, texels - 1.5))
    }

    struct Filter {
        let level: Int
        let mix, sharpness, fade: Float

        init(dx: SIMD2<Float>, dy: SIMD2<Float>) {
            let slot = SIMD2(Float(RasterGlyph3D.width), Float(RasterGlyph3D.height))
            let texels = max(simd_length(dx * slot), simd_length(dy * slot))
            let lod = min(6, log2(max(1, texels)))
            level = Int(lod)
            mix = lod - Float(level)
            sharpness = 1.6 / texels.clamped(0.04...1)
            fade = (texels - 1.5).clamped(0...1)
        }
    }

    func covers(_ uv: SIMD2<Float>, filter: Filter) -> Bool {
        guard uv.x.isFinite, uv.y.isFinite else { return false }
        var a = levels[filter.level].sample(uv)
        if filter.mix > 0 { a += (levels[filter.level + 1].sample(uv) - a) * filter.mix }
        let sharp = ((a - 0.45) * filter.sharpness + 0.5).clamped(0...1)
        return sharp + (min(a * 1.25, 1) - sharp) * filter.fade >= 0.4
    }
}
