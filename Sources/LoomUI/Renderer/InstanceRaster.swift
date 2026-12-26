import CLoomHost
import Foundation
import LoomCore
@_spi(LoomDesktop) import LoomUI

struct InstancePixels {
    let width: Int
    let height: Int
    let bgra: [UInt8]
}

struct InstanceTexture {
    let grid: LoomShaderInstanceGrid
    let width: Int
    let height: Int
    let bgra: [UInt8]
    let linear: Bool

    static func accepts(width: Int, height: Int) -> Bool {
        LoomShaderTextureSpec.valid(width, height)
    }

    init?(width: Int, height: Int, bgra: [UInt8], columns: Int = 1, rows: Int = 1, linear: Bool = true) {
        guard Self.accepts(width: width, height: height), bgra.count == width * height * 4,
              let grid = LoomShaderInstanceGrid(columns: columns, rows: rows) else { return nil }
        self.grid = grid
        self.width = width
        self.height = height
        self.bgra = bgra
        self.linear = linear
    }

    init?(_ pixels: InstancePixels, columns: Int, rows: Int, linear: Bool) {
        self.init(width: pixels.width, height: pixels.height, bgra: pixels.bgra, columns: columns, rows: rows, linear: linear)
    }

    @inline(__always)
    private func texel(_ i: Int) -> SIMD4<Float> {
        SIMD4(Float(bgra[i + 2]), Float(bgra[i + 1]), Float(bgra[i]), Float(bgra[i + 3])) / 255
    }

    func sample(_ uv: SIMD2<Float>) -> SIMD4<Float> {
        guard uv.x.isFinite, uv.y.isFinite else { return .zero }
        let x = min(1, max(0, uv.x)) * Float(width), y = min(1, max(0, uv.y)) * Float(height)
        if !linear { return texel((min(height - 1, Int(y)) * width + min(width - 1, Int(x))) * 4) }
        let i = x < 0.5 ? -1 : Int(x - 0.5), j = y < 0.5 ? -1 : Int(y - 0.5)
        let fx = x - 0.5 - Float(i), fy = y - 0.5 - Float(j)
        let left = max(0, i) * 4, right = min(width - 1, i + 1) * 4, top = max(0, j) * width * 4, bottom = min(height - 1, j + 1) * width * 4
        let a = texel(top + left) * (1 - fx) + texel(top + right) * fx
        let b = texel(bottom + left) * (1 - fx) + texel(bottom + right) * fx
        return a * (1 - fy) + b * fy
    }
}

final class InstanceRaster {
    private let width: Int
    private let height: Int
    private let scale: SIMD2<Float>
    private let fragment: LoomShaderMachine?
    private let texture: InstanceTexture?
    private let readsPictures: Bool
    private let tint: SIMD4<Float>
    private(set) var color: [SIMD4<Float>]

    init(width: Int, height: Int, size: CGSize, fragment: LoomShaderMachine?, texture: InstanceTexture?, inputs: [BoundInput] = [], arguments: [SIMD4<Float>], time: Float) {
        self.width = width
        self.height = height
        scale = SIMD2(Float(width) / Float(size.width), Float(height) / Float(size.height))
        self.fragment = fragment
        self.texture = texture
        readsPictures = texture != nil || !inputs.isEmpty
        let ink = arguments.first ?? .zero
        tint = SIMD4(ink.x * ink.w, ink.y * ink.w, ink.z * ink.w, ink.w)
        color = Array(repeating: .zero, count: width * height)
        if let fragment {
            fragment.begin(width: width, height: height, size: SIMD2(Float(size.width), Float(size.height)), time: time, arguments: arguments)
            guard readsPictures else { return }
            fragment.sampler = { image, uv, level in
                if let texture, image == .input0 { return texture.sample(uv) }
                guard image == .input0 || image == .input1, let input = image == .input0 ? inputs.first : inputs.dropFirst().first else { return .zero }
                return input.sample(uv, level: level ?? 0)
            }
        }
    }

    deinit {
        if readsPictures { fragment?.sampler = { _, _, _ in .zero } }
    }

    static func pixels(_ quads: [LoomShaderQuad], width: Int, height: Int, size: CGSize) -> (boxes: Double, covered: Double) {
        let scale = SIMD2(Float(width) / Float(size.width), Float(height) / Float(size.height))
        return quads.reduce((0, 0)) { total, quad in
            guard let box = quad.box(width: width, height: height, scale: scale) else { return total }
            let pixels = Double(box.x.count * box.y.count), w = Double(abs(quad.size.x * scale.x)), h = Double(abs(quad.size.y * scale.y))
            return (total.boxes + pixels, total.covered + min(pixels, w * h + w + h + 1))
        }
    }

    func draw(_ quads: [LoomShaderQuad], packed: [Float], size: CGSize, arguments: [SIMD4<Float>], time: Float) -> Bool {
        guard let fragment else { quads.forEach(draw); return true }
        if quads.isEmpty { return true }
        return fragment.drawRecords(packed, width: width, size: SIMD2(Float(size.width), Float(size.height)), arguments: arguments, time: time, into: &color)
    }

    func draw(_ quad: LoomShaderQuad) {
        var color: [SIMD4<Float>] = []
        swap(&color, &self.color)
        defer { swap(&color, &self.color) }
        let width = width, fragment = fragment, texture = texture, tint = tint, rect = quad.cellRect, opacity = quad.opacity
        fragment?.set(quad)
        quad.raster(width: width, height: height, scale: scale) { x, y, inside, px, py, u, v in
            let cellU = rect.x + u * rect.z, cellV = rect.y + v * rect.w, at = y * width + x
            if let fragment {
                fragment.set(.position, lanes: px, SIMD4(repeating: py))
                fragment.set(.instanceUV, lanes: u, v)
                fragment.set(.instanceCellUV, lanes: cellU, cellV)
                let made = fragment.run(inside)
                for i in 0 ..< 4 where inside[i] { Self.blend(SIMD4(made.x[i], made.y[i], made.z[i], made.w[i]), over: &color[at + i]) }
            } else if let texture {
                for i in 0 ..< 4 where inside[i] {
                    let texel = texture.sample(SIMD2(cellU[i], cellV[i]))
                    Self.blend((tint.w > 0 ? tint * texel.w : texel) * opacity, over: &color[at + i])
                }
            }
        }
    }

    @inline(__always)
    private static func blend(_ v: SIMD4<Float>, over color: inout SIMD4<Float>) {
        guard v.x.isFinite, v.y.isFinite, v.z.isFinite, v.w.isFinite else { return }
        let source = unit(v)
        color = unit(source + color * (1 - source.w))
    }

    @inline(__always)
    private static func unit(_ v: SIMD4<Float>) -> SIMD4<Float> {
        let positive = SIMD4<Float>.zero.replacing(with: v, where: v .> 0)
        return SIMD4<Float>.one.replacing(with: positive, where: positive .< 1)
    }

    static func bgra(_ color: [SIMD4<Float>], covers: Bool = true) -> [UInt8] {
        func byte(_ v: Float) -> UInt8 { UInt8(min(max(v, 0), 1) * 255 + 0.5) }
        var result = [UInt8](repeating: 0, count: color.count * 4)
        for (at, v) in color.enumerated() where v != .zero {
            let a = min(v.w, 1), most = covers ? a : 1
            result[at * 4] = byte(min(v.z, most))
            result[at * 4 + 1] = byte(min(v.y, most))
            result[at * 4 + 2] = byte(min(v.x, most))
            result[at * 4 + 3] = byte(a)
        }
        return result
    }
}
