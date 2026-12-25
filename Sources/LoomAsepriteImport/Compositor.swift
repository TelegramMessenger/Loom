import Foundation
import LoomGame

public struct LoomAsepriteCompositedFrame: Equatable {
    public let duration: Int
    public let width: Int
    public let height: Int
    public let pixels: [UInt8]
}

public struct LoomAsepriteSpriteBuild: Equatable {
    public let sheet: LoomSpriteSheet
    public let art: LoomPixelArt
}

private struct DirtyRect {
    var minX = Int.max
    var minY = Int.max
    var maxX = 0
    var maxY = 0

    @inline(__always)
    var isEmpty: Bool { minX >= maxX || minY >= maxY }

    @inline(__always)
    mutating func include(minX x0: Int, minY y0: Int, maxX x1: Int, maxY y1: Int) {
        if x0 >= x1 || y0 >= y1 { return }
        if x0 < minX { minX = x0 }
        if y0 < minY { minY = y0 }
        if x1 > maxX { maxX = x1 }
        if y1 > maxY { maxY = y1 }
    }

    @inline(__always)
    mutating func include(_ other: DirtyRect) {
        if !other.isEmpty { include(minX: other.minX, minY: other.minY, maxX: other.maxX, maxY: other.maxY) }
    }
}

private struct ResolvedCel {
    let cel: LoomAsepriteDocument.Cel
    let source: LoomAsepriteDocument.Cel
}

private struct CelResolver {
    private let frames: [LoomAsepriteDocument.Frame]
    private let layerCount: Int
    private let table: [Int32]

    init(_ frames: [LoomAsepriteDocument.Frame], layerCount: Int) {
        self.frames = frames
        self.layerCount = layerCount
        var hasLinked = false
        for frame in frames where !hasLinked {
            for cel in frame.cels {
                if case .linked = cel.kind {
                    hasLinked = true
                    break
                }
            }
        }
        if hasLinked, layerCount > 0, frames.count * layerCount <= 1 << 18 {
            var map = [Int32](repeating: -1, count: frames.count * layerCount)
            for (fi, frame) in frames.enumerated() {
                let rowBase = fi * layerCount
                for (ci, cel) in frame.cels.enumerated() where cel.layer >= 0 && cel.layer < layerCount {
                    if map[rowBase + cel.layer] < 0 { map[rowBase + cel.layer] = Int32(ci) }
                }
            }
            table = map
        } else {
            table = []
        }
    }

    @inline(__always)
    func resolve(_ cel: LoomAsepriteDocument.Cel) -> LoomAsepriteDocument.Cel? {
        guard case .linked = cel.kind else { return cel }
        return resolveLinked(cel)
    }

    private func resolveLinked(_ start: LoomAsepriteDocument.Cel) -> LoomAsepriteDocument.Cel? {
        var current = start
        var steps = 0
        let limit = frames.count + 1
        while case let .linked(frame) = current.kind {
            guard steps < limit, frame >= 0, frame < frames.count else { return nil }
            let next: LoomAsepriteDocument.Cel?
            if !table.isEmpty, current.layer >= 0, current.layer < layerCount {
                let idx = Int(table[frame * layerCount + current.layer])
                next = idx >= 0 ? frames[frame].cels[idx] : nil
            } else {
                next = frames[frame].cels.first(where: { $0.layer == current.layer })
            }
            guard let found = next else { return nil }
            current = found
            steps += 1
        }
        return current
    }
}

private struct BlendScratch {
    var scaledPalette = [UInt32](repeating: 0, count: 256)
    var groupBuffers: [[UInt32]] = []
}

@inline(__always)
private func clamp01(_ v: SIMD4<Float>) -> SIMD4<Float> {
    let zero = SIMD4<Float>.zero
    let one = SIMD4<Float>(repeating: 1)
    return v.replacing(with: zero, where: v .< zero).replacing(with: one, where: v .> one)
}

@inline(__always)
private func div255(_ x: SIMD4<Float>) -> SIMD4<Float> {
    let hi = SIMD4<Float>(repeating: Float(1.0 / 255.0))
    let lo = SIMD4<Float>(repeating: Float(1.0 / 255.0 - Double(Float(1.0 / 255.0))))
    return (x * lo).addingProduct(x, hi)
}

@inline(__always)
private func bytesToFloat(_ v: SIMD4<UInt32>) -> SIMD4<Float> {
    let bits = v | 0x4B00_0000
    return SIMD4<Float>(
        Float(bitPattern: bits[0]),
        Float(bitPattern: bits[1]),
        Float(bitPattern: bits[2]),
        Float(bitPattern: bits[3])
    ) - 0x1p23
}

@inline(__always)
private func floatToBytes(_ v: SIMD4<Float>) -> SIMD4<UInt32> {
    let near = v + 0x1p23
    let whole = near.replacing(with: near - 1, where: near - 0x1p23 .> v)
    return SIMD4<UInt32>(
        whole[0].bitPattern,
        whole[1].bitPattern,
        whole[2].bitPattern,
        whole[3].bitPattern
    ) & 0xFF
}

@inline(__always)
private func blendNormal1(_ color: UInt32, over pixel: UInt32, opacity: Float, isOpaque: Bool) -> UInt32 {
    let a = color & 0xFF
    if isOpaque && (a == 0xFF || (pixel & 0xFF) == 0) { return color }
    let sa = isOpaque ? (Float(a) / 255.0) : (Float(a) * opacity / 255.0)
    if (pixel & 0xFF) == 0 {
        return sa > 0 ? ((color & 0xFFFF_FF00) | UInt32(sa * 255.0 + 0.5)) : pixel
    }
    let da = Float(pixel & 0xFF) / 255.0
    let invSa = 1 - sa
    let alpha = sa + da * invSa
    guard alpha > 0 else { return pixel }
    let src = bytesToFloat(SIMD4<UInt32>((color >> 24) & 0xFF, (color >> 16) & 0xFF, (color >> 8) & 0xFF, 0))
    let dst = bytesToFloat(SIMD4<UInt32>((pixel >> 24) & 0xFF, (pixel >> 16) & 0xFF, (pixel >> 8) & 0xFF, 0))
    let rgb = (src * sa + (dst * da) * invSa) / alpha + 0.5
    let out = floatToBytes(rgb)
    return out[0] << 24 | out[1] << 16 | out[2] << 8 | UInt32(alpha * 255.0 + 0.5)
}

@inline(__always)
private func blendColor1<M: BlendMixer>(
    _ color: UInt32,
    over pixel: UInt32,
    opacity: Float,
    isOpaque: Bool,
    mixer: M.Type
) -> UInt32 {
    let a = color & 0xFF
    if isOpaque && (pixel & 0xFF) == 0 { return color }
    let sa = isOpaque ? (Float(a) / 255.0) : (Float(a) * opacity / 255.0)
    if (pixel & 0xFF) == 0 {
        return sa > 0 ? ((color & 0xFFFF_FF00) | UInt32(sa * 255.0 + 0.5)) : pixel
    }
    let da = Float(pixel & 0xFF) / 255.0
    let invSa = 1 - sa
    let alpha = sa + da * invSa
    guard alpha > 0 else { return pixel }
    let sr = Float((color >> 24) & 0xFF) / 255.0
    let sg = Float((color >> 16) & 0xFF) / 255.0
    let sb = Float((color >> 8) & 0xFF) / 255.0
    let br = Float((pixel >> 24) & 0xFF) / 255.0
    let bg = Float((pixel >> 16) & 0xFF) / 255.0
    let bb = Float((pixel >> 8) & 0xFF) / 255.0
    let m = M.mix(
        LoomAsepriteColor4(r: SIMD4(repeating: br), g: SIMD4(repeating: bg), b: SIMD4(repeating: bb)),
        LoomAsepriteColor4(r: SIMD4(repeating: sr), g: SIMD4(repeating: sg), b: SIMD4(repeating: sb))
    )
    let shares = SIMD4<Float>(sa * (1 - da), sa * da, da * invSa, 0) / alpha
    let srcV = SIMD4<Float>(sr, sg, sb, 0)
    let mixV = SIMD4<Float>(m.r[0], m.g[0], m.b[0], 0)
    let backV = SIMD4<Float>(br, bg, bb, 0)
    let combined = srcV * shares[0] + mixV * shares[1] + backV * shares[2]
    let out = floatToBytes(clamp01(combined) * 255.0 + 0.5)
    return out[0] << 24 | out[1] << 16 | out[2] << 8 | UInt32(alpha * 255.0 + 0.5)
}

@inline(__always)
private func blendGrayNormal1(_ gray: UInt8, alpha a: UInt8, over pixel: UInt32, opacity: Float, isOpaque: Bool) -> UInt32 {
    if isOpaque && (a == 0xFF || (pixel & 0xFF) == 0) { return UInt32(gray) &* 0x0101_0100 | UInt32(a) }
    let sa = isOpaque ? (Float(a) / 255.0) : (Float(a) * opacity / 255.0)
    if (pixel & 0xFF) == 0 {
        return sa > 0 ? (UInt32(gray) &* 0x0101_0100 | UInt32(sa * 255.0 + 0.5)) : pixel
    }
    let da = Float(pixel & 0xFF) / 255.0
    let invSa = 1 - sa
    let alpha = sa + da * invSa
    guard alpha > 0 else { return pixel }
    let dg = Float((pixel >> 8) & 0xFF)
    let outG = UInt32((Float(gray) * sa + (dg * da) * invSa) / alpha + 0.5)
    return outG &* 0x0101_0100 | UInt32(alpha * 255.0 + 0.5)
}

@inline(__always)
private func blendGrayMix1<M: ChannelMixer>(
    _ gray: UInt8,
    alpha a: UInt8,
    over pixel: UInt32,
    opacity: Float,
    isOpaque: Bool,
    mixer: M.Type
) -> UInt32 {
    if isOpaque && (pixel & 0xFF) == 0 { return UInt32(gray) &* 0x0101_0100 | UInt32(a) }
    let sa = isOpaque ? (Float(a) / 255.0) : (Float(a) * opacity / 255.0)
    if (pixel & 0xFF) == 0 {
        return sa > 0 ? (UInt32(gray) &* 0x0101_0100 | UInt32(sa * 255.0 + 0.5)) : pixel
    }
    let da = Float(pixel & 0xFF) / 255.0
    let invSa = 1 - sa
    let alpha = sa + da * invSa
    guard alpha > 0 else { return pixel }
    let sg = Float(gray) / 255.0
    let bg = Float((pixel >> 8) & 0xFF) / 255.0
    let mg = M.mixChannel(SIMD4<Float>(repeating: bg), SIMD4<Float>(repeating: sg))[0]
    let sourceShare = sa * (1 - da) / alpha
    let blendShare = sa * da / alpha
    let backdropShare = da * invSa / alpha
    let outG = UInt32(min(1, max(0, sg * sourceShare + mg * blendShare + bg * backdropShare)) * 255.0 + 0.5)
    return outG &* 0x0101_0100 | UInt32(alpha * 255.0 + 0.5)
}

private func blendPictureMode<M: BlendMixer>(
    _ picture: [UInt32],
    w: Int,
    x0: Int,
    x1: Int,
    y0: Int,
    y1: Int,
    opacity: Float,
    isOpaque: Bool,
    into canvas: inout [UInt32],
    mixer: M.Type
) {
    let quads = (x1 - x0) >> 2
    let vecEnd = x0 + (quads << 2)
    let f255 = SIMD4<Float>(repeating: 255.0)
    let one = SIMD4<Float>(repeating: 1.0)
    let half = SIMD4<Float>(repeating: 0.5)
    let maskFF = SIMD4<UInt32>(repeating: 0xFF)
    for y in y0 ..< y1 {
        let row = y * w
        for q in 0 ..< quads {
            let i = row + x0 + (q << 2)
            let c0 = picture[i], c1 = picture[i + 1], c2 = picture[i + 2], c3 = picture[i + 3]
            if ((c0 | c1 | c2 | c3) & 0xFF) != 0 {
                let d0 = canvas[i], d1 = canvas[i + 1], d2 = canvas[i + 2], d3 = canvas[i + 3]
                let src4 = SIMD4<UInt32>(c0, c1, c2, c3)
                let dst4 = SIMD4<UInt32>(d0, d1, d2, d3)
                let sA = bytesToFloat(src4 & maskFF)
                let sa = div255(isOpaque ? sA : (sA * opacity))
                let sr = div255(bytesToFloat((src4 &>> 24) & maskFF))
                let sg = div255(bytesToFloat((src4 &>> 16) & maskFF))
                let sb = div255(bytesToFloat((src4 &>> 8) & maskFF))
                let br = div255(bytesToFloat((dst4 &>> 24) & maskFF))
                let bg = div255(bytesToFloat((dst4 &>> 16) & maskFF))
                let bb = div255(bytesToFloat((dst4 &>> 8) & maskFF))
                let m = M.mix(LoomAsepriteColor4(r: br, g: bg, b: bb), LoomAsepriteColor4(r: sr, g: sg, b: sb))
                let invSa = one - sa
                let packed: SIMD4<UInt32>
                if (d0 & d1 & d2 & d3 & 0xFF) == 0xFF {
                    let outR = floatToBytes(clamp01(m.r * sa + br * invSa) * f255 + half)
                    let outG = floatToBytes(clamp01(m.g * sa + bg * invSa) * f255 + half)
                    let outB = floatToBytes(clamp01(m.b * sa + bb * invSa) * f255 + half)
                    packed = (outR &<< 24) | (outG &<< 16) | (outB &<< 8) | maskFF
                } else {
                    let da = div255(bytesToFloat(dst4 & maskFF))
                    let alpha = sa + da * invSa
                    let safeAlpha = alpha.replacing(with: one, where: alpha .== 0)
                    let sourceShare = sa * (one - da) / safeAlpha
                    let blendShare = sa * da / safeAlpha
                    let backdropShare = da * invSa / safeAlpha
                    let outR = floatToBytes(clamp01(sr * sourceShare + m.r * blendShare + br * backdropShare) * f255 + half)
                    let outG = floatToBytes(clamp01(sg * sourceShare + m.g * blendShare + bg * backdropShare) * f255 + half)
                    let outB = floatToBytes(clamp01(sb * sourceShare + m.b * blendShare + bb * backdropShare) * f255 + half)
                    let outA = floatToBytes(alpha * f255 + half)
                    packed = (outR &<< 24) | (outG &<< 16) | (outB &<< 8) | outA
                }
                let out4 = packed.replacing(with: dst4, where: sA .== 0)
                canvas[i] = out4[0]; canvas[i + 1] = out4[1]; canvas[i + 2] = out4[2]; canvas[i + 3] = out4[3]
            }
        }
        for x in vecEnd ..< x1 {
            let color = picture[row + x]
            if (color & 0xFF) != 0 {
                canvas[row + x] = blendColor1(color, over: canvas[row + x], opacity: opacity, isOpaque: isOpaque, mixer: M.self)
            }
        }
    }
}

private func draw32Mode<M: BlendMixer>(
    _ pixels: [UInt8],
    srcW: Int,
    dstW: Int,
    rowStart: Int,
    rowEnd: Int,
    colStart: Int,
    count: Int,
    celX: Int,
    celY: Int,
    opacity: Float,
    isOpaque: Bool,
    into canvas: inout [UInt32],
    mixer: M.Type
) {
    let quads = count >> 2
    let vecCount = quads << 2
    let f255 = SIMD4<Float>(repeating: 255.0)
    let one = SIMD4<Float>(repeating: 1.0)
    let half = SIMD4<Float>(repeating: 0.5)
    let maskFF = SIMD4<UInt32>(repeating: 0xFF)
    for row in rowStart ..< rowEnd {
        let fromBase = (row * srcW + colStart) * 4
        let toBase = (celY + row) * dstW + celX + colStart
        for q in 0 ..< quads {
            let p = fromBase + (q << 4)
            let a0 = pixels[p + 3], a1 = pixels[p + 7], a2 = pixels[p + 11], a3 = pixels[p + 15]
            if (a0 | a1 | a2 | a3) != 0 {
                let i = toBase + (q << 2)
                let d0 = canvas[i], d1 = canvas[i + 1], d2 = canvas[i + 2], d3 = canvas[i + 3]
                let dst4 = SIMD4<UInt32>(d0, d1, d2, d3)
                let sA = bytesToFloat(SIMD4<UInt32>(UInt32(a0), UInt32(a1), UInt32(a2), UInt32(a3)))
                let sa = div255(isOpaque ? sA : (sA * opacity))
                let sr = div255(bytesToFloat(SIMD4<UInt32>(UInt32(pixels[p]), UInt32(pixels[p + 4]), UInt32(pixels[p + 8]), UInt32(pixels[p + 12]))))
                let sg = div255(bytesToFloat(SIMD4<UInt32>(UInt32(pixels[p + 1]), UInt32(pixels[p + 5]), UInt32(pixels[p + 9]), UInt32(pixels[p + 13]))))
                let sb = div255(bytesToFloat(SIMD4<UInt32>(UInt32(pixels[p + 2]), UInt32(pixels[p + 6]), UInt32(pixels[p + 10]), UInt32(pixels[p + 14]))))
                let br = div255(bytesToFloat((dst4 &>> 24) & maskFF))
                let bg = div255(bytesToFloat((dst4 &>> 16) & maskFF))
                let bb = div255(bytesToFloat((dst4 &>> 8) & maskFF))
                let m = M.mix(LoomAsepriteColor4(r: br, g: bg, b: bb), LoomAsepriteColor4(r: sr, g: sg, b: sb))
                let invSa = one - sa
                let packed: SIMD4<UInt32>
                if (d0 & d1 & d2 & d3 & 0xFF) == 0xFF {
                    let outR = floatToBytes(clamp01(m.r * sa + br * invSa) * f255 + half)
                    let outG = floatToBytes(clamp01(m.g * sa + bg * invSa) * f255 + half)
                    let outB = floatToBytes(clamp01(m.b * sa + bb * invSa) * f255 + half)
                    packed = (outR &<< 24) | (outG &<< 16) | (outB &<< 8) | maskFF
                } else {
                    let da = div255(bytesToFloat(dst4 & maskFF))
                    let alpha = sa + da * invSa
                    let safeAlpha = alpha.replacing(with: one, where: alpha .== 0)
                    let sourceShare = sa * (one - da) / safeAlpha
                    let blendShare = sa * da / safeAlpha
                    let backdropShare = da * invSa / safeAlpha
                    let outR = floatToBytes(clamp01(sr * sourceShare + m.r * blendShare + br * backdropShare) * f255 + half)
                    let outG = floatToBytes(clamp01(sg * sourceShare + m.g * blendShare + bg * backdropShare) * f255 + half)
                    let outB = floatToBytes(clamp01(sb * sourceShare + m.b * blendShare + bb * backdropShare) * f255 + half)
                    let outA = floatToBytes(alpha * f255 + half)
                    packed = (outR &<< 24) | (outG &<< 16) | (outB &<< 8) | outA
                }
                let out4 = packed.replacing(with: dst4, where: sA .== 0)
                canvas[i] = out4[0]; canvas[i + 1] = out4[1]; canvas[i + 2] = out4[2]; canvas[i + 3] = out4[3]
            }
        }
        for x in vecCount ..< count {
            let p = fromBase + x * 4
            let a = pixels[p + 3]
            if a != 0 {
                let color = UInt32(pixels[p]) << 24 | UInt32(pixels[p + 1]) << 16 | UInt32(pixels[p + 2]) << 8 | UInt32(a)
                canvas[toBase + x] = blendColor1(color, over: canvas[toBase + x], opacity: opacity, isOpaque: isOpaque, mixer: M.self)
            }
        }
    }
}

private func draw16Separable<M: ChannelMixer>(
    _ pixels: [UInt8],
    srcW: Int,
    dstW: Int,
    rowStart: Int,
    rowEnd: Int,
    colStart: Int,
    count: Int,
    celX: Int,
    celY: Int,
    opacity: Float,
    isOpaque: Bool,
    into canvas: inout [UInt32],
    mixer: M.Type
) {
    let quads = count >> 2
    let vecCount = quads << 2
    let f255 = SIMD4<Float>(repeating: 255.0)
    let one = SIMD4<Float>(repeating: 1.0)
    let half = SIMD4<Float>(repeating: 0.5)
    let maskFF = SIMD4<UInt32>(repeating: 0xFF)
    let splat = SIMD4<UInt32>(repeating: 0x0101_0100)
    for row in rowStart ..< rowEnd {
        let fromBase = (row * srcW + colStart) * 2
        let toBase = (celY + row) * dstW + celX + colStart
        for q in 0 ..< quads {
            let p = fromBase + (q << 3)
            let a0 = pixels[p + 1], a1 = pixels[p + 3], a2 = pixels[p + 5], a3 = pixels[p + 7]
            if (a0 | a1 | a2 | a3) != 0 {
                let i = toBase + (q << 2)
                let d0 = canvas[i], d1 = canvas[i + 1], d2 = canvas[i + 2], d3 = canvas[i + 3]
                let dst4 = SIMD4<UInt32>(d0, d1, d2, d3)
                let sA = bytesToFloat(SIMD4<UInt32>(UInt32(a0), UInt32(a1), UInt32(a2), UInt32(a3)))
                let sa = div255(isOpaque ? sA : (sA * opacity))
                let sg = div255(bytesToFloat(SIMD4<UInt32>(UInt32(pixels[p]), UInt32(pixels[p + 2]), UInt32(pixels[p + 4]), UInt32(pixels[p + 6]))))
                let bg = div255(bytesToFloat((dst4 &>> 8) & maskFF))
                let mg = M.mixChannel(bg, sg)
                let invSa = one - sa
                let packed: SIMD4<UInt32>
                if (d0 & d1 & d2 & d3 & 0xFF) == 0xFF {
                    let outG = floatToBytes(clamp01(mg * sa + bg * invSa) * f255 + half)
                    packed = (outG &* splat) | maskFF
                } else {
                    let da = div255(bytesToFloat(dst4 & maskFF))
                    let alpha = sa + da * invSa
                    let safeAlpha = alpha.replacing(with: one, where: alpha .== 0)
                    let sourceShare = sa * (one - da) / safeAlpha
                    let blendShare = sa * da / safeAlpha
                    let backdropShare = da * invSa / safeAlpha
                    let outG = floatToBytes(clamp01(sg * sourceShare + mg * blendShare + bg * backdropShare) * f255 + half)
                    let outA = floatToBytes(alpha * f255 + half)
                    packed = (outG &* splat) | outA
                }
                let out4 = packed.replacing(with: dst4, where: sA .== 0)
                canvas[i] = out4[0]; canvas[i + 1] = out4[1]; canvas[i + 2] = out4[2]; canvas[i + 3] = out4[3]
            }
        }
        for x in vecCount ..< count {
            let p = fromBase + x * 2
            let a = pixels[p + 1]
            if a != 0 {
                canvas[toBase + x] = blendGrayMix1(pixels[p], alpha: a, over: canvas[toBase + x], opacity: opacity, isOpaque: isOpaque, mixer: M.self)
            }
        }
    }
}

private func draw8Mode<M: BlendMixer>(
    _ pixels: [UInt8],
    srcW: Int,
    dstW: Int,
    rowStart: Int,
    rowEnd: Int,
    colStart: Int,
    count: Int,
    celX: Int,
    celY: Int,
    colors: [UInt32],
    opacity: Float,
    isOpaque: Bool,
    into canvas: inout [UInt32],
    mixer: M.Type
) {
    let quads = count >> 2
    let vecCount = quads << 2
    let f255 = SIMD4<Float>(repeating: 255.0)
    let one = SIMD4<Float>(repeating: 1.0)
    let half = SIMD4<Float>(repeating: 0.5)
    let maskFF = SIMD4<UInt32>(repeating: 0xFF)
    for row in rowStart ..< rowEnd {
        let fromBase = row * srcW + colStart
        let toBase = (celY + row) * dstW + celX + colStart
        for q in 0 ..< quads {
            let x = q << 2
            let c0 = colors[Int(pixels[fromBase + x])]
            let c1 = colors[Int(pixels[fromBase + x + 1])]
            let c2 = colors[Int(pixels[fromBase + x + 2])]
            let c3 = colors[Int(pixels[fromBase + x + 3])]
            if (c0 | c1 | c2 | c3) != 0 {
                let i = toBase + x
                let d0 = canvas[i], d1 = canvas[i + 1], d2 = canvas[i + 2], d3 = canvas[i + 3]
                let src4 = SIMD4<UInt32>(c0, c1, c2, c3)
                let dst4 = SIMD4<UInt32>(d0, d1, d2, d3)
                let sA = bytesToFloat(src4 & maskFF)
                let sa = div255(isOpaque ? sA : (sA * opacity))
                let sr = div255(bytesToFloat((src4 &>> 24) & maskFF))
                let sg = div255(bytesToFloat((src4 &>> 16) & maskFF))
                let sb = div255(bytesToFloat((src4 &>> 8) & maskFF))
                let br = div255(bytesToFloat((dst4 &>> 24) & maskFF))
                let bg = div255(bytesToFloat((dst4 &>> 16) & maskFF))
                let bb = div255(bytesToFloat((dst4 &>> 8) & maskFF))
                let m = M.mix(LoomAsepriteColor4(r: br, g: bg, b: bb), LoomAsepriteColor4(r: sr, g: sg, b: sb))
                let invSa = one - sa
                let packed: SIMD4<UInt32>
                if (d0 & d1 & d2 & d3 & 0xFF) == 0xFF {
                    let outR = floatToBytes(clamp01(m.r * sa + br * invSa) * f255 + half)
                    let outG = floatToBytes(clamp01(m.g * sa + bg * invSa) * f255 + half)
                    let outB = floatToBytes(clamp01(m.b * sa + bb * invSa) * f255 + half)
                    packed = (outR &<< 24) | (outG &<< 16) | (outB &<< 8) | maskFF
                } else {
                    let da = div255(bytesToFloat(dst4 & maskFF))
                    let alpha = sa + da * invSa
                    let safeAlpha = alpha.replacing(with: one, where: alpha .== 0)
                    let sourceShare = sa * (one - da) / safeAlpha
                    let blendShare = sa * da / safeAlpha
                    let backdropShare = da * invSa / safeAlpha
                    let outR = floatToBytes(clamp01(sr * sourceShare + m.r * blendShare + br * backdropShare) * f255 + half)
                    let outG = floatToBytes(clamp01(sg * sourceShare + m.g * blendShare + bg * backdropShare) * f255 + half)
                    let outB = floatToBytes(clamp01(sb * sourceShare + m.b * blendShare + bb * backdropShare) * f255 + half)
                    let outA = floatToBytes(alpha * f255 + half)
                    packed = (outR &<< 24) | (outG &<< 16) | (outB &<< 8) | outA
                }
                let out4 = packed.replacing(with: dst4, where: sA .== 0)
                canvas[i] = out4[0]; canvas[i + 1] = out4[1]; canvas[i + 2] = out4[2]; canvas[i + 3] = out4[3]
            }
        }
        for x in vecCount ..< count {
            let color = colors[Int(pixels[fromBase + x])]
            if color != 0 {
                canvas[toBase + x] = blendColor1(color, over: canvas[toBase + x], opacity: opacity, isOpaque: isOpaque, mixer: M.self)
            }
        }
    }
}

@inline(__always)
private func packSpriteFrame(
    _ canvas: [UInt32],
    w: Int,
    dirty: DirtyRect,
    originX: Int,
    originY: Int,
    atlasW: Int,
    fw: Int,
    fh: Int,
    table: inout ColorTable,
    indices: inout [UInt8]
) {
    guard !dirty.isEmpty else { return }
    let x0 = dirty.minX, x1 = dirty.maxX
    let y0 = dirty.minY, y1 = dirty.maxY
    var lastColor: UInt32 = 0, lastIndex: UInt8 = 0
    if x1 <= fw && y1 <= fh {
        for y in y0 ..< y1 {
            let rowBase = y * w
            let toBase = (originY + y) * atlasW + originX
            for x in x0 ..< x1 {
                let color = canvas[rowBase + x]
                if (color & 0xFF) != 0 {
                    if color != lastColor {
                        lastColor = color
                        lastIndex = table.index(of: color)
                    }
                    indices[toBase + x] = lastIndex
                }
            }
        }
    } else {
        for y in y0 ..< y1 {
            let rowBase = y * w
            let toBase = (originY + y) * atlasW + originX
            let inY = y < fh
            for x in x0 ..< x1 {
                let color = canvas[rowBase + x]
                if (color & 0xFF) == 0 { continue }
                if color != lastColor {
                    lastColor = color
                    lastIndex = table.index(of: color)
                }
                if inY && x < fw { indices[toBase + x] = lastIndex }
            }
        }
    }
}

extension LoomAsepriteDocument {
    public func compositedFrames() throws -> [LoomAsepriteCompositedFrame] {
        var composited: [LoomAsepriteCompositedFrame] = []
        composited.reserveCapacity(frames.count)
        let w = width
        try composeFrames { frame, canvas, dirty in
            var pixels = [UInt8](repeating: 0, count: canvas.count * 4)
            if !dirty.isEmpty {
                let x0 = dirty.minX, x1 = dirty.maxX
                let y0 = dirty.minY, y1 = dirty.maxY
                guard y0 >= 0, y1 <= height, x0 >= 0, x1 <= w, canvas.count >= y1 * w, pixels.count >= y1 * w * 4 else { return }
                for y in y0 ..< y1 {
                    let rowBase = y * w
                    for x in x0 ..< x1 {
                        let color = canvas[rowBase + x]
                        let dst = (rowBase + x) * 4
                        pixels[dst] = UInt8(truncatingIfNeeded: color >> 24)
                        pixels[dst + 1] = UInt8(truncatingIfNeeded: color >> 16)
                        pixels[dst + 2] = UInt8(truncatingIfNeeded: color >> 8)
                        pixels[dst + 3] = UInt8(truncatingIfNeeded: color)
                    }
                }
            }
            composited.append(LoomAsepriteCompositedFrame(duration: frame.duration, width: width, height: height, pixels: pixels))
        }
        return composited
    }

    private func composeFrames(_ body: (Frame, [UInt32], DirtyRect) -> Void) throws {
        let cells = width * height
        guard cells * 4 * frames.count <= LoomAseprite.maxComposite else {
            throw LoomAsepriteError("aseprite frames composite to more than \(LoomAseprite.maxComposite >> 20) MB")
        }
        let tree = LayerTree(self)
        let resolver = CelResolver(frames, layerCount: layers.count)
        var resolvedPerFrame = [[ResolvedCel]]()
        resolvedPerFrame.reserveCapacity(frames.count)
        var totalDrawn = 0
        var isCounted = [Bool](repeating: false, count: layers.count)
        var countedLayers: [Int] = []
        for frame in frames {
            var frameResolved: [ResolvedCel] = []
            frameResolved.reserveCapacity(frame.cels.count)
            for cel in frame.cels where tree.isShown[cel.layer] {
                guard let source = resolver.resolve(cel) else { continue }
                frameResolved.append(ResolvedCel(cel: cel, source: source))
                totalDrawn += source.width * source.height
                var group = tree.group[cel.layer]
                while let layer = group, !isCounted[layer] {
                    isCounted[layer] = true
                    countedLayers.append(layer)
                    if tree.needsPicture[layer] { totalDrawn += cells }
                    group = tree.group[layer]
                }
            }
            for layer in countedLayers { isCounted[layer] = false }
            countedLayers.removeAll(keepingCapacity: true)
            resolvedPerFrame.append(frameResolved)
        }
        guard totalDrawn <= LoomAseprite.maxDrawn else {
            throw LoomAsepriteError("aseprite cels cover more than \(LoomAseprite.maxDrawn) pixels in total")
        }
        let clearPalette = indexedColors(clearing: transparentIndex)
        let bgPalette = indexedColors(clearing: nil)
        let clearAllOpaque = clearPalette.allSatisfy { $0 == 0 || ($0 & 0xFF) == 0xFF }
        let bgAllOpaque = bgPalette.allSatisfy { $0 == 0 || ($0 & 0xFF) == 0xFF }
        let palettes = IndexedPalettes(clear: clearPalette, clearAllOpaque: clearAllOpaque, background: bgPalette, backgroundAllOpaque: bgAllOpaque)

        var canvas = [UInt32](repeating: 0, count: cells)
        var celsByLayer = [[ResolvedCel]](repeating: [], count: layers.count)
        var touchedLayers: [Int] = []
        var scratch = BlendScratch()
        var previousDirty = DirtyRect()

        for frameIndex in frames.indices {
            if !previousDirty.isEmpty {
                clearDirty(&canvas, dirty: previousDirty)
            }
            for layer in touchedLayers { celsByLayer[layer].removeAll(keepingCapacity: true) }
            touchedLayers.removeAll(keepingCapacity: true)
            for resolved in resolvedPerFrame[frameIndex] {
                let layer = resolved.cel.layer
                if celsByLayer[layer].isEmpty { touchedLayers.append(layer) }
                celsByLayer[layer].append(resolved)
            }
            var dirty = DirtyRect()
            try compose(tree.top, of: tree, cels: celsByLayer, palettes: palettes, depth: 0, scratch: &scratch, into: &canvas, dirty: &dirty)
            previousDirty = dirty
            body(frames[frameIndex], canvas, dirty)
        }
    }

    @inline(__always)
    private func clearDirty(_ buffer: inout [UInt32], dirty: DirtyRect) {
        let w = width, x0 = dirty.minX, x1 = dirty.maxX
        let y0 = dirty.minY, y1 = dirty.maxY
        guard y0 >= 0, y1 <= height, x0 >= 0, x1 <= w, buffer.count >= y1 * w else { return }
        for y in y0 ..< y1 {
            let rowBase = y * w
            for x in x0 ..< x1 {
                buffer[rowBase + x] = 0
            }
        }
    }

    private struct IndexedPalettes {
        let clear: [UInt32]
        let clearAllOpaque: Bool
        let background: [UInt32]
        let backgroundAllOpaque: Bool
    }

    private func compose(
        _ siblings: [Int],
        of tree: LayerTree,
        cels: [[ResolvedCel]],
        palettes: IndexedPalettes,
        depth groupDepth: Int,
        scratch: inout BlendScratch,
        into canvas: inout [UInt32],
        dirty: inout DirtyRect
    ) throws {
        var items: [(order: Int, zIndex: Int, layer: Int, resolved: ResolvedCel?)] = []
        items.reserveCapacity(siblings.count)
        var needsSort = false
        for (order, layer) in siblings.enumerated() {
            if tree.children[layer].isEmpty {
                for resolved in cels[layer] {
                    let z = resolved.cel.zIndex
                    if z != 0 { needsSort = true }
                    items.append((order + z, z, layer, resolved))
                }
            } else if tree.isShown[layer] {
                items.append((order, 0, layer, nil))
            }
        }
        if needsSort {
            items.sort { $0.order < $1.order || ($0.order == $1.order && $0.zIndex < $1.zIndex) }
        }
        for item in items {
            let layer = layers[item.layer]
            guard item.resolved != nil || tree.draws(item.layer, cels) else { continue }
            guard let mode = LoomAsepriteBlendMode(rawValue: layer.blendMode, isGray: depth == 16) else {
                throw LoomAsepriteError("aseprite layer \(layer.name) has blend mode \(layer.blendMode), which this reader doesn't know")
            }
            if let resolved = item.resolved {
                guard depth != 8 || !palette.isEmpty else {
                    throw LoomAsepriteError("aseprite indexed sprite is missing its palette chunk")
                }
                let colors = layer.isBackground ? palettes.background : palettes.clear
                let allOpaque = layer.isBackground ? palettes.backgroundAllOpaque : palettes.clearAllOpaque
                draw(resolved.source, placedAs: resolved.cel, colors: colors, allOpaque: allOpaque, mode: mode, scratch: &scratch, into: &canvas, dirty: &dirty)
            } else if !tree.needsPicture[item.layer] {
                try compose(tree.children[item.layer], of: tree, cels: cels, palettes: palettes, depth: groupDepth, scratch: &scratch, into: &canvas, dirty: &dirty)
            } else {
                if scratch.groupBuffers.count <= groupDepth {
                    scratch.groupBuffers.append([UInt32](repeating: 0, count: width * height))
                }
                var picture = [UInt32]()
                swap(&picture, &scratch.groupBuffers[groupDepth])
                var groupDirty = DirtyRect()
                try compose(tree.children[item.layer], of: tree, cels: cels, palettes: palettes, depth: groupDepth + 1, scratch: &scratch, into: &picture, dirty: &groupDirty)
                if !groupDirty.isEmpty {
                    blendPicture(picture, groupDirty: groupDirty, opacity: Float(layer.opacity) / 255.0, mode: mode, into: &canvas, dirty: &dirty)
                    clearDirty(&picture, dirty: groupDirty)
                }
                swap(&picture, &scratch.groupBuffers[groupDepth])
            }
        }
    }

    private func blendPicture(
        _ picture: [UInt32],
        groupDirty: DirtyRect,
        opacity: Float,
        mode: LoomAsepriteBlendMode,
        into canvas: inout [UInt32],
        dirty: inout DirtyRect
    ) {
        let w = width, x0 = groupDirty.minX, x1 = groupDirty.maxX
        let y0 = groupDirty.minY, y1 = groupDirty.maxY
        guard opacity > 0, y0 >= 0, y1 <= height, x0 >= 0, x1 <= w, picture.count >= y1 * w, canvas.count >= y1 * w else { return }
        let isOpaque = opacity == 1
        let canvasEmpty = dirty.isEmpty
        dirty.include(groupDirty)

        if canvasEmpty {
            if isOpaque {
                for y in y0 ..< y1 {
                    let row = y * w
                    for x in x0 ..< x1 {
                        let color = picture[row + x]
                        if (color & 0xFF) != 0 { canvas[row + x] = color }
                    }
                }
                return
            }
            for y in y0 ..< y1 {
                let row = y * w
                for x in x0 ..< x1 {
                    let color = picture[row + x]
                    let a = color & 0xFF
                    if a != 0 {
                        canvas[row + x] = (color & 0xFFFF_FF00) | UInt32(Float(a) * opacity + 0.5)
                    }
                }
            }
            return
        }

        if mode == .normal {
            let quads = (x1 - x0) >> 2
            let vecEnd = x0 + (quads << 2)
            let f255 = SIMD4<Float>(repeating: 255.0)
            let one = SIMD4<Float>(repeating: 1.0)
            let half = SIMD4<Float>(repeating: 0.5)
            let maskFF = SIMD4<UInt32>(repeating: 0xFF)
            for y in y0 ..< y1 {
                let row = y * w
                for q in 0 ..< quads {
                    let i = row + x0 + (q << 2)
                    let c0 = picture[i], c1 = picture[i + 1], c2 = picture[i + 2], c3 = picture[i + 3]
                    let a0 = c0 & 0xFF, a1 = c1 & 0xFF, a2 = c2 & 0xFF, a3 = c3 & 0xFF
                    if (a0 | a1 | a2 | a3) != 0 {
                        let out4: SIMD4<UInt32>
                        if isOpaque && (a0 & a1 & a2 & a3) == 0xFF {
                            out4 = SIMD4<UInt32>(c0, c1, c2, c3)
                        } else {
                            let d0 = canvas[i], d1 = canvas[i + 1], d2 = canvas[i + 2], d3 = canvas[i + 3]
                            let src4 = SIMD4<UInt32>(c0, c1, c2, c3)
                            let dst4 = SIMD4<UInt32>(d0, d1, d2, d3)
                            let sA = bytesToFloat(src4 & maskFF)
                            let sa = div255(isOpaque ? sA : (sA * opacity))
                            let sR = bytesToFloat((src4 &>> 24) & maskFF)
                            let sG = bytesToFloat((src4 &>> 16) & maskFF)
                            let sB = bytesToFloat((src4 &>> 8) & maskFF)
                            let dR = bytesToFloat((dst4 &>> 24) & maskFF)
                            let dG = bytesToFloat((dst4 &>> 16) & maskFF)
                            let dB = bytesToFloat((dst4 &>> 8) & maskFF)
                            let invSa = one - sa
                            let packed: SIMD4<UInt32>
                            if (d0 & d1 & d2 & d3 & 0xFF) == 0xFF {
                                let outR = floatToBytes(sR * sa + dR * invSa + half)
                                let outG = floatToBytes(sG * sa + dG * invSa + half)
                                let outB = floatToBytes(sB * sa + dB * invSa + half)
                                packed = (outR &<< 24) | (outG &<< 16) | (outB &<< 8) | maskFF
                            } else {
                                let da = div255(bytesToFloat(dst4 & maskFF))
                                let alpha = sa + da * invSa
                                let safeAlpha = alpha.replacing(with: one, where: alpha .== 0)
                                let outR = floatToBytes((sR * sa + (dR * da) * invSa) / safeAlpha + half)
                                let outG = floatToBytes((sG * sa + (dG * da) * invSa) / safeAlpha + half)
                                let outB = floatToBytes((sB * sa + (dB * da) * invSa) / safeAlpha + half)
                                let outA = floatToBytes(alpha * f255 + half)
                                packed = (outR &<< 24) | (outG &<< 16) | (outB &<< 8) | outA
                            }
                            out4 = packed.replacing(with: dst4, where: sA .== 0)
                        }
                        canvas[i] = out4[0]; canvas[i + 1] = out4[1]; canvas[i + 2] = out4[2]; canvas[i + 3] = out4[3]
                    }
                }
                for x in vecEnd ..< x1 {
                    let color = picture[row + x]
                    if (color & 0xFF) != 0 {
                        canvas[row + x] = blendNormal1(color, over: canvas[row + x], opacity: opacity, isOpaque: isOpaque)
                    }
                }
            }
            return
        }

        switch mode {
        case .normal: return
        case .multiply: blendPictureMode(picture, w: w, x0: x0, x1: x1, y0: y0, y1: y1, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: MultiplyMix.self)
        case .screen: blendPictureMode(picture, w: w, x0: x0, x1: x1, y0: y0, y1: y1, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: ScreenMix.self)
        case .overlay: blendPictureMode(picture, w: w, x0: x0, x1: x1, y0: y0, y1: y1, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: OverlayMix.self)
        case .darken: blendPictureMode(picture, w: w, x0: x0, x1: x1, y0: y0, y1: y1, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: DarkenMix.self)
        case .lighten: blendPictureMode(picture, w: w, x0: x0, x1: x1, y0: y0, y1: y1, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: LightenMix.self)
        case .colorDodge: blendPictureMode(picture, w: w, x0: x0, x1: x1, y0: y0, y1: y1, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: ColorDodgeMix.self)
        case .colorBurn: blendPictureMode(picture, w: w, x0: x0, x1: x1, y0: y0, y1: y1, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: ColorBurnMix.self)
        case .hardLight: blendPictureMode(picture, w: w, x0: x0, x1: x1, y0: y0, y1: y1, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: HardLightMix.self)
        case .softLight: blendPictureMode(picture, w: w, x0: x0, x1: x1, y0: y0, y1: y1, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: SoftLightMix.self)
        case .difference: blendPictureMode(picture, w: w, x0: x0, x1: x1, y0: y0, y1: y1, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: DifferenceMix.self)
        case .exclusion: blendPictureMode(picture, w: w, x0: x0, x1: x1, y0: y0, y1: y1, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: ExclusionMix.self)
        case .addition: blendPictureMode(picture, w: w, x0: x0, x1: x1, y0: y0, y1: y1, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: AdditionMix.self)
        case .subtract: blendPictureMode(picture, w: w, x0: x0, x1: x1, y0: y0, y1: y1, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: SubtractMix.self)
        case .divide: blendPictureMode(picture, w: w, x0: x0, x1: x1, y0: y0, y1: y1, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: DivideMix.self)
        case .hue: blendPictureMode(picture, w: w, x0: x0, x1: x1, y0: y0, y1: y1, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: HueMix.self)
        case .saturation: blendPictureMode(picture, w: w, x0: x0, x1: x1, y0: y0, y1: y1, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: SaturationMix.self)
        case .color: blendPictureMode(picture, w: w, x0: x0, x1: x1, y0: y0, y1: y1, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: ColorMix.self)
        case .luminosity: blendPictureMode(picture, w: w, x0: x0, x1: x1, y0: y0, y1: y1, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: LuminosityMix.self)
        }
    }

    private func draw(
        _ source: Cel,
        placedAs cel: Cel,
        colors: [UInt32],
        allOpaque: Bool,
        mode: LoomAsepriteBlendMode,
        scratch: inout BlendScratch,
        into canvas: inout [UInt32],
        dirty: inout DirtyRect
    ) {
        let colStart = max(0, -cel.x)
        let colEnd = max(colStart, min(source.width, width - cel.x))
        let rowStart = max(0, -cel.y)
        let rowEnd = max(rowStart, min(source.height, height - cel.y))
        guard colStart < colEnd, rowStart < rowEnd else { return }

        let opacity = Float(cel.opacity) / 255.0 * Float(layers[cel.layer].opacity) / 255.0
        guard opacity > 0 else { return }
        let isOpaque = opacity == 1
        let canvasEmpty = dirty.isEmpty
        let pixels = source.pixels
        let srcW = source.width
        let dstW = width
        let count = colEnd - colStart

        dirty.include(minX: cel.x + colStart, minY: cel.y + rowStart, maxX: cel.x + colEnd, maxY: cel.y + rowEnd)

        switch depth {
        case 32:
            draw32(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count,
                   celX: cel.x, celY: cel.y, opacity: opacity, isOpaque: isOpaque, canvasEmpty: canvasEmpty, mode: mode, into: &canvas)
        case 16:
            draw16(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count,
                   celX: cel.x, celY: cel.y, opacity: opacity, isOpaque: isOpaque, canvasEmpty: canvasEmpty, mode: mode, into: &canvas)
        case 8:
            draw8(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count,
                  celX: cel.x, celY: cel.y, colors: colors, allOpaque: allOpaque, opacity: opacity, isOpaque: isOpaque, canvasEmpty: canvasEmpty, mode: mode, scratch: &scratch, into: &canvas)
        default:
            return
        }
    }

    private func draw32(
        _ pixels: [UInt8],
        srcW: Int,
        dstW: Int,
        rowStart: Int,
        rowEnd: Int,
        colStart: Int,
        count: Int,
        celX: Int,
        celY: Int,
        opacity: Float,
        isOpaque: Bool,
        canvasEmpty: Bool,
        mode: LoomAsepriteBlendMode,
        into canvas: inout [UInt32]
    ) {
        guard rowStart >= 0, colStart >= 0, count > 0,
              (rowEnd - 1) * srcW + colStart + count <= pixels.count / 4,
              celY + rowStart >= 0, celX + colStart >= 0,
              (celY + rowEnd - 1) * dstW + celX + colStart + count <= canvas.count else { return }

        if canvasEmpty {
            if isOpaque {
                for row in rowStart ..< rowEnd {
                    let fromBase = (row * srcW + colStart) * 4
                    let toBase = (celY + row) * dstW + celX + colStart
                    for x in 0 ..< count {
                        let p = fromBase + x * 4
                        let a = pixels[p + 3]
                        canvas[toBase + x] = a != 0
                            ? (UInt32(pixels[p]) << 24 | UInt32(pixels[p + 1]) << 16 | UInt32(pixels[p + 2]) << 8 | UInt32(a))
                            : 0
                    }
                }
                return
            }
            for row in rowStart ..< rowEnd {
                let fromBase = (row * srcW + colStart) * 4
                let toBase = (celY + row) * dstW + celX + colStart
                for x in 0 ..< count {
                    let p = fromBase + x * 4
                    let a = pixels[p + 3]
                    if a != 0 {
                        let ea = UInt32(Float(a) * opacity + 0.5)
                        canvas[toBase + x] = UInt32(pixels[p]) << 24 | UInt32(pixels[p + 1]) << 16 | UInt32(pixels[p + 2]) << 8 | ea
                    }
                }
            }
            return
        }

        if mode == .normal {
            let quads = count >> 2
            let vecCount = quads << 2
            let f255 = SIMD4<Float>(repeating: 255.0)
            let one = SIMD4<Float>(repeating: 1.0)
            let half = SIMD4<Float>(repeating: 0.5)
            let maskFF = SIMD4<UInt32>(repeating: 0xFF)
            for row in rowStart ..< rowEnd {
                let fromBase = (row * srcW + colStart) * 4
                let toBase = (celY + row) * dstW + celX + colStart
                for q in 0 ..< quads {
                    let p = fromBase + (q << 4)
                    let a0 = pixels[p + 3], a1 = pixels[p + 7], a2 = pixels[p + 11], a3 = pixels[p + 15]
                    if (a0 | a1 | a2 | a3) != 0 {
                        let i = toBase + (q << 2)
                        let out4: SIMD4<UInt32>
                        if isOpaque && (a0 & a1 & a2 & a3) == 0xFF {
                            out4 = SIMD4<UInt32>(
                                UInt32(pixels[p]) << 24 | UInt32(pixels[p + 1]) << 16 | UInt32(pixels[p + 2]) << 8 | 0xFF,
                                UInt32(pixels[p + 4]) << 24 | UInt32(pixels[p + 5]) << 16 | UInt32(pixels[p + 6]) << 8 | 0xFF,
                                UInt32(pixels[p + 8]) << 24 | UInt32(pixels[p + 9]) << 16 | UInt32(pixels[p + 10]) << 8 | 0xFF,
                                UInt32(pixels[p + 12]) << 24 | UInt32(pixels[p + 13]) << 16 | UInt32(pixels[p + 14]) << 8 | 0xFF
                            )
                        } else {
                            let d0 = canvas[i], d1 = canvas[i + 1], d2 = canvas[i + 2], d3 = canvas[i + 3]
                            let dst4 = SIMD4<UInt32>(d0, d1, d2, d3)
                            let sA = bytesToFloat(SIMD4<UInt32>(UInt32(a0), UInt32(a1), UInt32(a2), UInt32(a3)))
                            let sa = div255(isOpaque ? sA : (sA * opacity))
                            let sR = bytesToFloat(SIMD4<UInt32>(UInt32(pixels[p]), UInt32(pixels[p + 4]), UInt32(pixels[p + 8]), UInt32(pixels[p + 12])))
                            let sG = bytesToFloat(SIMD4<UInt32>(UInt32(pixels[p + 1]), UInt32(pixels[p + 5]), UInt32(pixels[p + 9]), UInt32(pixels[p + 13])))
                            let sB = bytesToFloat(SIMD4<UInt32>(UInt32(pixels[p + 2]), UInt32(pixels[p + 6]), UInt32(pixels[p + 10]), UInt32(pixels[p + 14])))
                            let dR = bytesToFloat((dst4 &>> 24) & maskFF)
                            let dG = bytesToFloat((dst4 &>> 16) & maskFF)
                            let dB = bytesToFloat((dst4 &>> 8) & maskFF)
                            let invSa = one - sa
                            let packed: SIMD4<UInt32>
                            if (d0 & d1 & d2 & d3 & 0xFF) == 0xFF {
                                let outR = floatToBytes(sR * sa + dR * invSa + half)
                                let outG = floatToBytes(sG * sa + dG * invSa + half)
                                let outB = floatToBytes(sB * sa + dB * invSa + half)
                                packed = (outR &<< 24) | (outG &<< 16) | (outB &<< 8) | maskFF
                            } else {
                                let da = div255(bytesToFloat(dst4 & maskFF))
                                let alpha = sa + da * invSa
                                let safeAlpha = alpha.replacing(with: one, where: alpha .== 0)
                                let outR = floatToBytes((sR * sa + (dR * da) * invSa) / safeAlpha + half)
                                let outG = floatToBytes((sG * sa + (dG * da) * invSa) / safeAlpha + half)
                                let outB = floatToBytes((sB * sa + (dB * da) * invSa) / safeAlpha + half)
                                let outA = floatToBytes(alpha * f255 + half)
                                packed = (outR &<< 24) | (outG &<< 16) | (outB &<< 8) | outA
                            }
                            out4 = packed.replacing(with: dst4, where: sA .== 0)
                        }
                        canvas[i] = out4[0]; canvas[i + 1] = out4[1]; canvas[i + 2] = out4[2]; canvas[i + 3] = out4[3]
                    }
                }
                for x in vecCount ..< count {
                    let p = fromBase + x * 4
                    let a = pixels[p + 3]
                    if a != 0 {
                        let color = UInt32(pixels[p]) << 24 | UInt32(pixels[p + 1]) << 16 | UInt32(pixels[p + 2]) << 8 | UInt32(a)
                        canvas[toBase + x] = blendNormal1(color, over: canvas[toBase + x], opacity: opacity, isOpaque: isOpaque)
                    }
                }
            }
            return
        }

        switch mode {
        case .normal: return
        case .multiply: draw32Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: MultiplyMix.self)
        case .screen: draw32Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: ScreenMix.self)
        case .overlay: draw32Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: OverlayMix.self)
        case .darken: draw32Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: DarkenMix.self)
        case .lighten: draw32Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: LightenMix.self)
        case .colorDodge: draw32Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: ColorDodgeMix.self)
        case .colorBurn: draw32Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: ColorBurnMix.self)
        case .hardLight: draw32Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: HardLightMix.self)
        case .softLight: draw32Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: SoftLightMix.self)
        case .difference: draw32Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: DifferenceMix.self)
        case .exclusion: draw32Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: ExclusionMix.self)
        case .addition: draw32Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: AdditionMix.self)
        case .subtract: draw32Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: SubtractMix.self)
        case .divide: draw32Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: DivideMix.self)
        case .hue: draw32Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: HueMix.self)
        case .saturation: draw32Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: SaturationMix.self)
        case .color: draw32Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: ColorMix.self)
        case .luminosity: draw32Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: LuminosityMix.self)
        }
    }

    private func draw16(
        _ pixels: [UInt8],
        srcW: Int,
        dstW: Int,
        rowStart: Int,
        rowEnd: Int,
        colStart: Int,
        count: Int,
        celX: Int,
        celY: Int,
        opacity: Float,
        isOpaque: Bool,
        canvasEmpty: Bool,
        mode: LoomAsepriteBlendMode,
        into canvas: inout [UInt32]
    ) {
        guard rowStart >= 0, colStart >= 0, count > 0,
              (rowEnd - 1) * srcW + colStart + count <= pixels.count / 2,
              celY + rowStart >= 0, celX + colStart >= 0,
              (celY + rowEnd - 1) * dstW + celX + colStart + count <= canvas.count else { return }

        if canvasEmpty {
            if isOpaque {
                for row in rowStart ..< rowEnd {
                    let fromBase = (row * srcW + colStart) * 2
                    let toBase = (celY + row) * dstW + celX + colStart
                    for x in 0 ..< count {
                        let p = fromBase + x * 2
                        let a = pixels[p + 1]
                        canvas[toBase + x] = a != 0 ? (UInt32(pixels[p]) &* 0x0101_0100 | UInt32(a)) : 0
                    }
                }
                return
            }
            for row in rowStart ..< rowEnd {
                let fromBase = (row * srcW + colStart) * 2
                let toBase = (celY + row) * dstW + celX + colStart
                for x in 0 ..< count {
                    let p = fromBase + x * 2
                    let a = pixels[p + 1]
                    if a != 0 {
                        canvas[toBase + x] = UInt32(pixels[p]) &* 0x0101_0100 | UInt32(Float(a) * opacity + 0.5)
                    }
                }
            }
            return
        }

        if mode == .normal {
            let quads = count >> 2
            let vecCount = quads << 2
            let f255 = SIMD4<Float>(repeating: 255.0)
            let one = SIMD4<Float>(repeating: 1.0)
            let half = SIMD4<Float>(repeating: 0.5)
            let maskFF = SIMD4<UInt32>(repeating: 0xFF)
            let splat = SIMD4<UInt32>(repeating: 0x0101_0100)
            for row in rowStart ..< rowEnd {
                let fromBase = (row * srcW + colStart) * 2
                let toBase = (celY + row) * dstW + celX + colStart
                for q in 0 ..< quads {
                    let p = fromBase + (q << 3)
                    let a0 = pixels[p + 1], a1 = pixels[p + 3], a2 = pixels[p + 5], a3 = pixels[p + 7]
                    if (a0 | a1 | a2 | a3) != 0 {
                        let i = toBase + (q << 2)
                        let out4: SIMD4<UInt32>
                        if isOpaque && (a0 & a1 & a2 & a3) == 0xFF {
                            out4 = SIMD4<UInt32>(
                                UInt32(pixels[p]) &* 0x0101_0100 | 0xFF,
                                UInt32(pixels[p + 2]) &* 0x0101_0100 | 0xFF,
                                UInt32(pixels[p + 4]) &* 0x0101_0100 | 0xFF,
                                UInt32(pixels[p + 6]) &* 0x0101_0100 | 0xFF
                            )
                        } else {
                            let d0 = canvas[i], d1 = canvas[i + 1], d2 = canvas[i + 2], d3 = canvas[i + 3]
                            let dst4 = SIMD4<UInt32>(d0, d1, d2, d3)
                            let sA = bytesToFloat(SIMD4<UInt32>(UInt32(a0), UInt32(a1), UInt32(a2), UInt32(a3)))
                            let sa = div255(isOpaque ? sA : (sA * opacity))
                            let sG = bytesToFloat(SIMD4<UInt32>(UInt32(pixels[p]), UInt32(pixels[p + 2]), UInt32(pixels[p + 4]), UInt32(pixels[p + 6])))
                            let dG = bytesToFloat((dst4 &>> 8) & maskFF)
                            let invSa = one - sa
                            let packed: SIMD4<UInt32>
                            if (d0 & d1 & d2 & d3 & 0xFF) == 0xFF {
                                let outG = floatToBytes(sG * sa + dG * invSa + half)
                                packed = (outG &* splat) | maskFF
                            } else {
                                let da = div255(bytesToFloat(dst4 & maskFF))
                                let alpha = sa + da * invSa
                                let safeAlpha = alpha.replacing(with: one, where: alpha .== 0)
                                let outG = floatToBytes((sG * sa + (dG * da) * invSa) / safeAlpha + half)
                                let outA = floatToBytes(alpha * f255 + half)
                                packed = (outG &* splat) | outA
                            }
                            out4 = packed.replacing(with: dst4, where: sA .== 0)
                        }
                        canvas[i] = out4[0]; canvas[i + 1] = out4[1]; canvas[i + 2] = out4[2]; canvas[i + 3] = out4[3]
                    }
                }
                for x in vecCount ..< count {
                    let p = fromBase + x * 2
                    let a = pixels[p + 1]
                    if a != 0 {
                        canvas[toBase + x] = blendGrayNormal1(pixels[p], alpha: a, over: canvas[toBase + x], opacity: opacity, isOpaque: isOpaque)
                    }
                }
            }
            return
        }

        switch mode {
        case .multiply: draw16Separable(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: MultiplyMix.self)
        case .screen: draw16Separable(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: ScreenMix.self)
        case .overlay: draw16Separable(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: OverlayMix.self)
        case .darken: draw16Separable(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: DarkenMix.self)
        case .lighten: draw16Separable(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: LightenMix.self)
        case .colorDodge: draw16Separable(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: ColorDodgeMix.self)
        case .colorBurn: draw16Separable(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: ColorBurnMix.self)
        case .hardLight: draw16Separable(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: HardLightMix.self)
        case .softLight: draw16Separable(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: SoftLightMix.self)
        case .difference: draw16Separable(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: DifferenceMix.self)
        case .exclusion: draw16Separable(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: ExclusionMix.self)
        case .addition: draw16Separable(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: AdditionMix.self)
        case .subtract: draw16Separable(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: SubtractMix.self)
        case .divide: draw16Separable(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: DivideMix.self)
        default: return
        }
    }

    private func draw8(
        _ pixels: [UInt8],
        srcW: Int,
        dstW: Int,
        rowStart: Int,
        rowEnd: Int,
        colStart: Int,
        count: Int,
        celX: Int,
        celY: Int,
        colors: [UInt32],
        allOpaque: Bool,
        opacity: Float,
        isOpaque: Bool,
        canvasEmpty: Bool,
        mode: LoomAsepriteBlendMode,
        scratch: inout BlendScratch,
        into canvas: inout [UInt32]
    ) {
        guard rowStart >= 0, colStart >= 0, count > 0, colors.count == 256,
              (rowEnd - 1) * srcW + colStart + count <= pixels.count,
              celY + rowStart >= 0, celX + colStart >= 0,
              (celY + rowEnd - 1) * dstW + celX + colStart + count <= canvas.count else { return }

        if isOpaque && (canvasEmpty || (mode == .normal && allOpaque)) {
            for row in rowStart ..< rowEnd {
                let fromBase = row * srcW + colStart
                let toBase = (celY + row) * dstW + celX + colStart
                for x in 0 ..< count {
                    let color = colors[Int(pixels[fromBase + x])]
                    if color != 0 { canvas[toBase + x] = color }
                }
            }
            return
        }

        if canvasEmpty {
            for i in 0 ..< 256 {
                let c = colors[i]
                if c != 0 {
                    scratch.scaledPalette[i] = (c & 0xFFFF_FF00) | UInt32(Float(c & 0xFF) * opacity + 0.5)
                } else {
                    scratch.scaledPalette[i] = 0
                }
            }
            let scaled = scratch.scaledPalette
            for row in rowStart ..< rowEnd {
                let fromBase = row * srcW + colStart
                let toBase = (celY + row) * dstW + celX + colStart
                for x in 0 ..< count {
                    let color = scaled[Int(pixels[fromBase + x])]
                    if color != 0 { canvas[toBase + x] = color }
                }
            }
            return
        }

        if mode == .normal {
            let quads = count >> 2
            let vecCount = quads << 2
            let f255 = SIMD4<Float>(repeating: 255.0)
            let one = SIMD4<Float>(repeating: 1.0)
            let half = SIMD4<Float>(repeating: 0.5)
            let maskFF = SIMD4<UInt32>(repeating: 0xFF)
            for row in rowStart ..< rowEnd {
                let fromBase = row * srcW + colStart
                let toBase = (celY + row) * dstW + celX + colStart
                for q in 0 ..< quads {
                    let x = q << 2
                    let c0 = colors[Int(pixels[fromBase + x])]
                    let c1 = colors[Int(pixels[fromBase + x + 1])]
                    let c2 = colors[Int(pixels[fromBase + x + 2])]
                    let c3 = colors[Int(pixels[fromBase + x + 3])]
                    if (c0 | c1 | c2 | c3) != 0 {
                        let i = toBase + x
                        let d0 = canvas[i], d1 = canvas[i + 1], d2 = canvas[i + 2], d3 = canvas[i + 3]
                        let src4 = SIMD4<UInt32>(c0, c1, c2, c3)
                        let dst4 = SIMD4<UInt32>(d0, d1, d2, d3)
                        let sA = bytesToFloat(src4 & maskFF)
                        let sa = div255(isOpaque ? sA : (sA * opacity))
                        let sR = bytesToFloat((src4 &>> 24) & maskFF)
                        let sG = bytesToFloat((src4 &>> 16) & maskFF)
                        let sB = bytesToFloat((src4 &>> 8) & maskFF)
                        let dR = bytesToFloat((dst4 &>> 24) & maskFF)
                        let dG = bytesToFloat((dst4 &>> 16) & maskFF)
                        let dB = bytesToFloat((dst4 &>> 8) & maskFF)
                        let invSa = one - sa
                        let packed: SIMD4<UInt32>
                        if (d0 & d1 & d2 & d3 & 0xFF) == 0xFF {
                            let outR = floatToBytes(sR * sa + dR * invSa + half)
                            let outG = floatToBytes(sG * sa + dG * invSa + half)
                            let outB = floatToBytes(sB * sa + dB * invSa + half)
                            packed = (outR &<< 24) | (outG &<< 16) | (outB &<< 8) | maskFF
                        } else {
                            let da = div255(bytesToFloat(dst4 & maskFF))
                            let alpha = sa + da * invSa
                            let safeAlpha = alpha.replacing(with: one, where: alpha .== 0)
                            let outR = floatToBytes((sR * sa + (dR * da) * invSa) / safeAlpha + half)
                            let outG = floatToBytes((sG * sa + (dG * da) * invSa) / safeAlpha + half)
                            let outB = floatToBytes((sB * sa + (dB * da) * invSa) / safeAlpha + half)
                            let outA = floatToBytes(alpha * f255 + half)
                            packed = (outR &<< 24) | (outG &<< 16) | (outB &<< 8) | outA
                        }
                        let out4 = packed.replacing(with: dst4, where: sA .== 0)
                        canvas[i] = out4[0]; canvas[i + 1] = out4[1]; canvas[i + 2] = out4[2]; canvas[i + 3] = out4[3]
                    }
                }
                for x in vecCount ..< count {
                    let color = colors[Int(pixels[fromBase + x])]
                    if color != 0 {
                        canvas[toBase + x] = blendNormal1(color, over: canvas[toBase + x], opacity: opacity, isOpaque: isOpaque)
                    }
                }
            }
            return
        }

        switch mode {
        case .normal: return
        case .multiply: draw8Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, colors: colors, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: MultiplyMix.self)
        case .screen: draw8Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, colors: colors, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: ScreenMix.self)
        case .overlay: draw8Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, colors: colors, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: OverlayMix.self)
        case .darken: draw8Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, colors: colors, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: DarkenMix.self)
        case .lighten: draw8Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, colors: colors, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: LightenMix.self)
        case .colorDodge: draw8Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, colors: colors, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: ColorDodgeMix.self)
        case .colorBurn: draw8Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, colors: colors, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: ColorBurnMix.self)
        case .hardLight: draw8Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, colors: colors, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: HardLightMix.self)
        case .softLight: draw8Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, colors: colors, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: SoftLightMix.self)
        case .difference: draw8Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, colors: colors, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: DifferenceMix.self)
        case .exclusion: draw8Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, colors: colors, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: ExclusionMix.self)
        case .addition: draw8Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, colors: colors, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: AdditionMix.self)
        case .subtract: draw8Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, colors: colors, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: SubtractMix.self)
        case .divide: draw8Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, colors: colors, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: DivideMix.self)
        case .hue: draw8Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, colors: colors, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: HueMix.self)
        case .saturation: draw8Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, colors: colors, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: SaturationMix.self)
        case .color: draw8Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, colors: colors, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: ColorMix.self)
        case .luminosity: draw8Mode(pixels, srcW: srcW, dstW: dstW, rowStart: rowStart, rowEnd: rowEnd, colStart: colStart, count: count, celX: celX, celY: celY, colors: colors, opacity: opacity, isOpaque: isOpaque, into: &canvas, mixer: LuminosityMix.self)
        }
    }

    private func indexedColors(clearing transparent: Int?) -> [UInt32] {
        (0 ..< 256).map { index in
            guard index < palette.count, index != transparent, palette[index] & 0xFF != 0 else { return 0 }
            return palette[index]
        }
    }
}

private struct LayerTree {
    private(set) var isShown: [Bool] = []
    private(set) var top: [Int] = []
    private(set) var children: [[Int]]
    private(set) var group: [Int?]
    private(set) var needsPicture: [Bool] = []

    init(_ document: LoomAsepriteDocument) {
        let layers = document.layers
        children = [[Int]](repeating: [], count: layers.count)
        group = [Int?](repeating: nil, count: layers.count)
        var parents: [Int] = []
        for (index, layer) in layers.enumerated() {
            parents.removeLast(max(0, parents.count - layer.childLevel))
            isShown.append(layer.visible && !parents.contains { !isShown[$0] })
            if document.compositesGroups, let parent = parents.last(where: { layers[$0].kind == .group }) {
                group[index] = parent
                children[parent].append(index)
            } else {
                top.append(index)
            }
            parents.append(index)
        }
        needsPicture = [Bool](repeating: false, count: layers.count)
        for index in layers.indices.reversed() where layers[index].kind == .group {
            needsPicture[index] = layers[index].opacity != 255 || layers[index].blendMode != 0
                || children[index].contains { layers[$0].kind == .group ? needsPicture[$0] : layers[$0].blendMode != 0 }
        }
    }

    func draws(_ layer: Int, _ cels: [[ResolvedCel]]) -> Bool {
        !cels[layer].isEmpty || children[layer].contains { draws($0, cels) }
    }
}

private struct ColorTable {
    private static let slotMask = 255
    private var slotColors = [UInt32](repeating: 0, count: 256)
    private var slotIndices = [UInt8](repeating: 0, count: 256)
    private var overflow = Set<UInt32>()
    private(set) var colors: [UInt32] = []

    var count: Int { colors.count + overflow.count }

    @inline(__always)
    mutating func index(of color: UInt32) -> UInt8 {
        var slot = Int((color &* 0x9E37_79B1) >> 24)
        while slotColors[slot] != color {
            if slotColors[slot] == 0 {
                guard colors.count < LoomPixelArt.maxColors else {
                    overflow.insert(color)
                    return 0
                }
                colors.append(color)
                slotColors[slot] = color
                slotIndices[slot] = UInt8(colors.count)
                break
            }
            slot = (slot &+ 1) & Self.slotMask
        }
        return slotIndices[slot]
    }
}

extension LoomAsepriteDocument {
    public func makeSpriteSheet(named: String, columns: Int? = nil, margin: Int = 0, spacing: Int = 0, frameWidth: Int? = nil, frameHeight: Int? = nil) throws -> LoomAsepriteSpriteBuild {
        guard !frames.isEmpty else { throw LoomAsepriteError("aseprite has no frames") }
        let fw = frameWidth ?? width, fh = frameHeight ?? height
        guard fw >= 1, fh >= 1, fw <= LoomPixelArt.maxSide, fh <= LoomPixelArt.maxSide else {
            throw LoomAsepriteError("aseprite frame [\(fw), \(fh)] is too large for pixel art (limit \(LoomPixelArt.maxSide))")
        }
        let columns = columns ?? max(1, Int((Double(frames.count)).squareRoot().rounded()))
        let rows = (frames.count + columns - 1) / columns
        let atlasW = margin * 2 + columns * fw + (columns - 1) * spacing
        let atlasH = margin * 2 + rows * fh + (rows - 1) * spacing
        guard atlasW <= LoomPixelArt.maxSide, atlasH <= LoomPixelArt.maxSide else {
            throw LoomAsepriteError("aseprite atlas is \(atlasW) by \(atlasH), pixel art is limited to \(LoomPixelArt.maxSide)")
        }

        var table = ColorTable()
        var indices = [UInt8](repeating: 0, count: atlasW * atlasH)
        var frameIndex = 0
        let w = width
        try composeFrames { _, canvas, dirty in
            let originX = margin + frameIndex % columns * (fw + spacing)
            let originY = margin + frameIndex / columns * (fh + spacing)
            packSpriteFrame(canvas, w: w, dirty: dirty, originX: originX, originY: originY, atlasW: atlasW, fw: fw, fh: fh, table: &table, indices: &indices)
            frameIndex += 1
        }
        guard table.count <= LoomPixelArt.maxColors else {
            throw LoomAsepriteError("aseprite sprite has \(table.count) colours, limit \(LoomPixelArt.maxColors) — flatten the art or reduce the palette")
        }
        let ordered = table.colors.enumerated().sorted { $0.element < $1.element }
        var sortedColors: [UInt32] = []
        sortedColors.reserveCapacity(ordered.count)
        var sortedIndices = [UInt8](repeating: 0, count: 256)
        var needsRemap = false
        for (newIndex, pair) in ordered.enumerated() {
            sortedColors.append(pair.element)
            let mapped = UInt8(newIndex + 1)
            sortedIndices[pair.offset + 1] = mapped
            if pair.offset != newIndex { needsRemap = true }
        }
        if needsRemap {
            for i in indices.indices {
                let idx = indices[i]
                if idx != 0 { indices[i] = sortedIndices[Int(idx)] }
            }
        }
        let art = LoomPixelArt(width: atlasW, height: atlasH, palette: [0] + sortedColors, indices: indices)
        let clips = try makeClips(durations: frames.map(\.duration))
        let sheet = LoomSpriteSheet(image: named, frameWidth: fw, frameHeight: fh, columns: columns, margin: margin, spacing: spacing, clips: clips)
        return LoomAsepriteSpriteBuild(sheet: sheet, art: art)
    }

    private func makeClips(durations: [Int]) throws -> [LoomSpriteClip] {
        var clips: [LoomSpriteClip] = []
        var used = Set<String>()
        for tag in tags {
            let sequence = tag.playedFrames(limit: LoomSpriteSheet.maxFramesPerClip)
            guard sequence.count <= LoomSpriteSheet.maxFramesPerClip else {
                throw LoomAsepriteError("aseprite tag \(tag.name) needs \(sequence.count) frames, limit \(LoomSpriteSheet.maxFramesPerClip)")
            }
            var name = tag.name.isEmpty ? "clip\(clips.count)" : tag.name
            if used.contains(name) {
                var counter = 2
                while used.contains("\(name)\(counter)") { counter += 1 }
                name = "\(name)\(counter)"
            }
            used.insert(name)
            clips.append(LoomSpriteClip(name: name, frames: sequence, fps: Self.fps(durations[tag.from ... tag.to]), holds: Self.holds(sequence, durations), loop: tag.repeatCount == 0))
        }
        if clips.isEmpty {
            let played = durations.prefix(LoomSpriteSheet.maxFramesPerClip)
            let sequence = played.indices.map(Int32.init)
            clips = [LoomSpriteClip(name: "default", frames: sequence, fps: played.count > 1 ? Self.fps(played) : 0, holds: Self.holds(sequence, Array(played)))]
        }
        return clips
    }

    private static func holds(_ frames: [Int32], _ durations: [Int]) -> [Double] {
        let seconds = frames.map { frame -> Double in
            let index = Int(frame)
            return Double(max(1, durations.indices.contains(index) ? durations[index] : 100)) / 1000
        }
        return seconds.count > 1 && seconds.contains { $0 != seconds[0] } ? seconds : []
    }

    private static func fps(_ durations: ArraySlice<Int>) -> Float {
        let average = durations.isEmpty ? 0 : durations.reduce(0, +) / durations.count
        return min(max(average > 0 ? 1000.0 / Float(average) : 10, 0), 240)
    }
}

extension LoomAsepriteDocument.Tag {
    func playedFrames(limit: Int) -> [Int32] {
        let forward = (from ... to).map(Int32.init), backward = Array(forward.reversed())
        let turns = direction == .pingPong || direction == .pingPongReverse
        let first = direction == .forward || direction == .pingPong ? forward : backward
        let second = turns ? Array(first.reversed()) : first
        if repeatCount == 0 { return turns ? first + second.dropFirst().dropLast() : first }
        let shared = turns && first.count > 1 ? 1 : 0
        var frames = first, pass = 1
        while pass < repeatCount, frames.count + first.count - shared <= limit {
            frames += (pass % 2 == 1 ? second : first).dropFirst(shared)
            pass += 1
        }
        return frames
    }
}
