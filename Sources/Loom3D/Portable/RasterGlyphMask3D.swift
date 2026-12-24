import Foundation

struct RasterGlyphMask3D {
    static let width = 40, height = 64
    private static let levels: [(offset: Int, width: Int, height: Int)] = {
        var result: [(Int, Int, Int)] = [], offset = 0, w = width, h = height
        while true {
            result.append((offset, w, h))
            if w == 1 && h == 1 { return result }
            offset += w * h
            w = max(1, w / 2)
            h = max(1, h / 2)
        }
    }()

    private var pixels: [UInt8] = []
    var bytes: Int { pixels.capacity }

    init(_ mask: [UInt8]? = nil) {
        guard let mask, mask.count == Self.width * Self.height, let last = Self.levels.last else { return }
        pixels.reserveCapacity(last.offset + 1)
        pixels.append(contentsOf: mask)
        for level in 1..<Self.levels.count {
            let from = Self.levels[level - 1], to = Self.levels[level]
            for y in 0..<to.height {
                for x in 0..<to.width {
                    let first = x * from.width / to.width, last = (x + 1) * from.width / to.width
                    let top = from.offset + y * 2 * from.width
                    var sum = 0
                    for i in first..<last { sum += Int(pixels[top + i]) + Int(pixels[top + i + from.width]) }
                    pixels.append(UInt8((sum + last - first) / (2 * (last - first))))
                }
            }
        }
    }

    private func sample(_ uv: SIMD2<Float>, level: Int) -> Float {
        let l = Self.levels[level]
        let x = max(0, min(Float(l.width - 1), uv.x * Float(l.width) - 0.5))
        let y = max(0, min(Float(l.height - 1), uv.y * Float(l.height) - 0.5))
        let a = l.offset + Int(y) * l.width + Int(x), b = a + (Int(x) + 1 < l.width ? 1 : 0)
        let down = Int(y) + 1 < l.height ? l.width : 0, fx = x - Float(Int(x))
        let top = Float(pixels[a]) * (1 - fx) + Float(pixels[b]) * fx
        let bottom = Float(pixels[a + down]) * (1 - fx) + Float(pixels[b + down]) * fx
        return (top + (bottom - top) * (y - Float(Int(y)))) / 255
    }

    func ink(_ uv: SIMD2<Float>, _ dx: SIMD2<Float>, _ dy: SIMD2<Float>) -> Float {
        guard !pixels.isEmpty, uv.x.isFinite, uv.y.isFinite else { return 0 }
        let size = SIMD2(Float(Self.width), Float(Self.height))
        let x = dx * size, y = dy * size, xx = (x * x).sum(), yy = (y * y).sum()
        guard xx.isFinite, yy.isFinite else { return 0 }
        let texels = max(xx, yy).squareRoot(), minor = max(1, min(xx, yy).squareRoot())
        let taps = max(1, Int(min(4, texels / minor).rounded()))
        let lod = min(Float(Self.levels.count - 1), log2(max(minor, texels / Float(taps))))
        let level = Int(lod), part = lod - Float(level)
        func filtered(_ at: SIMD2<Float>) -> Float {
            let a = sample(at, level: level)
            return part > 0 ? a + (sample(at, level: level + 1) - a) * part : a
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
}
