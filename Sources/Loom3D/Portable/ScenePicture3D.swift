import Foundation
import LoomCore
import LoomSIMD
import LoomUI

public final class ScenePicture3D {
    struct Level {
        var width: Int
        var height: Int
        var texels: [SIMD4<UInt8>]

        var half: Level {
            let across = max(1, width / 2), down = max(1, height / 2)
            var made = Level(width: across, height: down, texels: [])
            made.texels.reserveCapacity(across * down)
            for y in 0..<down {
                let upper = y * 2 * width, lower = min(y * 2 + 1, height - 1) * width
                for x in 0..<across {
                    let left = x * 2, right = min(left + 1, width - 1)
                    var sum = SIMD4<UInt16>(repeating: 2)
                    for at in [upper + left, upper + right, lower + left, lower + right] { sum &+= SIMD4(truncatingIfNeeded: texels[at]) }
                    made.texels.append(SIMD4(truncatingIfNeeded: sum &>> 2))
                }
            }
            return made
        }
    }

    private(set) var levels: [Level]
    private let reservation: LoomTextureReservation

    public init?(width: Int, height: Int, bgra read: (_ count: Int) -> [UInt8]?) {
        guard let reservation = LoomTextureReservation(width: width, height: height, mipmapped: true),
              let bytes = read(width * height * 4), bytes.count == width * height * 4 else { return nil }
        self.reservation = reservation
        levels = [Level(width: width, height: height, texels: (0..<width * height).map { SIMD4(bytes[$0 * 4 + 2], bytes[$0 * 4 + 1], bytes[$0 * 4], bytes[$0 * 4 + 3]) })]
    }

    var bytes: Int { levels.reduce(0) { $0 + $1.texels.count * 4 } }

    func reduce() {
        while let last = levels.last, last.width > 1 || last.height > 1 { levels.append(last.half) }
    }
}

extension Scene3DModel {
    func picturesMove(from start: Double, to end: Double) -> Bool { nodes.contains { $0.shown && $0.gloss?.moves(from: start, to: end) == true } }

    func syncMaterialInputs(_ make: (Value) -> MaterialInputs3D?) {
        if materialSourcesDirty {
            materialSourcesDirty = false
            let wanted = Set(nodes.compactMap(\.materialSource))
            if materialTextures.keys.contains(where: { !wanted.contains($0) }) {
                materialTextures = materialTextures.filter { wanted.contains($0.key) }
            }
            for source in wanted where materialTextures[source] == nil { materialTextures[source] = make(source) }
            for n in nodes { n.materialInputs = n.materialSource.flatMap { materialTextures[$0] } }
        }
        for inputs in materialTextures.values { inputs.refresh() }
    }
}

final class ScenePictures3D: MaterialInputs3D {
    private let specs: [LoomShaderTextureSpec]
    private let find: (String) -> ScenePicture3D?
    private let changed: () -> Void
    private(set) var pictures: [ScenePicture3D?]

    init?(_ source: Value, find: @escaping (String) -> ScenePicture3D?, changed: @escaping () -> Void) {
        guard let specs = LoomShaderTextureSpec.list(source) else { return nil }
        self.specs = specs
        self.find = find
        self.changed = changed
        pictures = Array(repeating: nil, count: specs.count)
    }

    var bytes: Int { pictures.reduce(0) { $0 + ($1?.bytes ?? 0) } }

    func refresh() {
        for (index, spec) in specs.enumerated() where pictures[index] == nil {
            guard let picture = spec.asset.flatMap(find) else { continue }
            if spec.mipmapped { picture.reduce() }
            pictures[index] = picture
            changed()
        }
    }

    func sampler(_ index: Int, decodes: Bool) -> RasterSampler3D? {
        guard pictures.indices.contains(index), let picture = pictures[index] else { return nil }
        let spec = specs[index]
        return RasterSampler3D(levels: spec.mipmapped ? picture.levels : [picture.levels[0]], wrap: spec.wrap, isSharp: spec.filter == .nearest, table: decodes ? SceneLight3D.decoded : [])
    }
}

extension RasterTexture3D {
    var sampler: RasterSampler3D {
        RasterSampler3D(levels: [ScenePicture3D.Level(width: width, height: height, texels: texels)], wrap: .repeat, isSharp: false, table: SceneLight3D.decoded)
    }
}

struct RasterSampler3D {
    let levels: [ScenePicture3D.Level]
    let wrap: LoomShaderTextureSpec.Wrap
    let isSharp: Bool
    let table: [Float]

    var isReduced: Bool { levels.count > 1 }

    func sample(_ uv: SIMD2<Float>, across: SIMD2<Float> = .zero, down: SIMD2<Float> = .zero) -> F4 {
        guard uv.x.isFinite, uv.y.isFinite else { return .zero }
        guard isReduced else { return sample(uv, levels[0]) }
        let size = SIMD2(Float(levels[0].width), Float(levels[0].height)), x = across * size, y = down * size
        let spread = max((x * x).sum(), (y * y).sum())
        guard spread > 1 else { return sample(uv, levels[0]) }
        let level = min(0.5 * log2(spread), Float(levels.count - 1)), whole = Int(level)
        let near = sample(uv, levels[whole])
        return level == Float(whole) ? near : near + (sample(uv, levels[whole + 1]) - near) * (level - Float(whole))
    }

    private func sample(_ uv: SIMD2<Float>, _ level: ScenePicture3D.Level) -> F4 {
        let x = place(uv.x, level.width), y = place(uv.y, level.height)
        if isSharp { return texel(level, x.share < 0.5 ? x.first : x.second, y.share < 0.5 ? y.first : y.second) }
        let upper = texel(level, x.first, y.first) * (1 - x.share) + texel(level, x.second, y.first) * x.share
        let lower = texel(level, x.first, y.second) * (1 - x.share) + texel(level, x.second, y.second) * x.share
        return upper * (1 - y.share) + lower * y.share
    }

    @inline(__always)
    private func texel(_ level: ScenePicture3D.Level, _ x: Int, _ y: Int) -> F4 {
        guard x >= 0, y >= 0 else { return .zero }
        let texel = level.texels[y * level.width + x]
        guard !table.isEmpty else { return F4(Float(texel.x), Float(texel.y), Float(texel.z), Float(texel.w)) / 255 }
        return F4(table[Int(texel.x)], table[Int(texel.y)], table[Int(texel.z)], Float(texel.w) / 255)
    }

    @inline(__always)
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
