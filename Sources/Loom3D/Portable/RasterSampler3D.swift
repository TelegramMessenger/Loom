import Foundation
import LoomSIMD
import LoomUI

struct RasterSampler3D {
    private enum Source {
        case sprite(SceneSprite3D)
        case model(RasterTexture3D)
    }

    private let source: Source
    private let sizes: [SIMD2<Int>]
    private let wrap: LoomShaderTextureSpec.Wrap
    private let isSharp: Bool
    private let decodes: Bool

    var isReduced: Bool { sizes.count > 1 }

    init(_ sprite: SceneSprite3D, _ spec: LoomShaderTextureSpec, decodes: Bool) {
        source = .sprite(sprite)
        sizes = sprite.levels.prefix(spec.mipmapped ? sprite.levels.count : 1).map { SIMD2($0.width, $0.height) }
        (wrap, isSharp, self.decodes) = (spec.wrap, spec.filter == .nearest, decodes)
    }

    init(_ texture: RasterTexture3D) {
        source = .model(texture)
        sizes = [SIMD2(texture.width, texture.height)]
        (wrap, isSharp, decodes) = (.repeat, false, true)
    }

    func sample(_ uv: SIMD2<Float>, across: SIMD2<Float> = .zero, down: SIMD2<Float> = .zero) -> F4 {
        guard uv.x.isFinite, uv.y.isFinite else { return .zero }
        guard isReduced else { return sample(uv, 0) }
        let size = SIMD2(Float(sizes[0].x), Float(sizes[0].y)), x = across * size, y = down * size
        let spread = max((x * x).sum(), (y * y).sum())
        guard spread > 1 else { return sample(uv, 0) }
        let level = min(0.5 * log2(spread), Float(sizes.count - 1)), whole = Int(level)
        let near = sample(uv, whole)
        return level == Float(whole) ? near : near + (sample(uv, whole + 1) - near) * (level - Float(whole))
    }

    private func sample(_ uv: SIMD2<Float>, _ level: Int) -> F4 {
        let x = place(uv.x, sizes[level].x), y = place(uv.y, sizes[level].y)
        if isSharp { return texel(level, x.share < 0.5 ? x.first : x.second, y.share < 0.5 ? y.first : y.second) }
        let upper = texel(level, x.first, y.first) * (1 - x.share) + texel(level, x.second, y.first) * x.share
        let lower = texel(level, x.first, y.second) * (1 - x.share) + texel(level, x.second, y.second) * x.share
        return upper * (1 - y.share) + lower * y.share
    }

    private func texel(_ level: Int, _ x: Int, _ y: Int) -> F4 {
        guard x >= 0, y >= 0 else { return .zero }
        let texel: SIMD4<UInt8>
        switch source {
        case let .sprite(sprite):
            let picture = sprite.levels[level], at = (y * picture.width + x) * 4
            texel = SIMD4(picture.bgra[at + 2], picture.bgra[at + 1], picture.bgra[at], picture.bgra[at + 3])
        case let .model(texture): texel = texture.texels[y * texture.width + x]
        }
        return decodes ? SceneLight3D.color(texel) : F4(Float(texel.x), Float(texel.y), Float(texel.z), Float(texel.w)) / 255
    }

    private func place(_ part: Float, _ size: Int) -> (first: Int, second: Int, share: Float) {
        var folded = part
        switch wrap {
        case .clamp: folded = min(max(part, 0), 1)
        case .repeat: folded = part - part.rounded(.down)
        case .mirror:
            folded = part - 2 * (part / 2).rounded(.down)
            if folded > 1 { folded = 2 - folded }
        case .zero: folded = min(max(part, -1), 2)
        }
        let at = folded * Float(size) - 0.5, left = at.rounded(.down), first = Int(left), second = first + 1
        switch wrap {
        case .clamp, .mirror: return (max(first, 0), min(second, size - 1), at - left)
        case .repeat: return (first < 0 ? size - 1 : first, second < size ? second : 0, at - left)
        case .zero: return (first < size ? first : -1, second < size ? second : -1, at - left)
        }
    }
}
