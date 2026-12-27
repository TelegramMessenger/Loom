@testable import Loom3D
import LoomSIMD

final class RasterLane3D {
    static let bandHeight = RasterShaderBand3D.bandHeight
    static let samplesX = SIMD4<Float>(0.375, 0.875, 0.125, 0.625)
    static let samplesY = SIMD4<Float>(0.125, 0.375, 0.625, 0.875)
    private static let wholeDoubles = 0x1p52

    private var textures: [(shared: RasterTexture3D, own: RasterTexture3D)] = []

    func ownTextures(_ shared: [RasterTexture3D]) -> [RasterTexture3D] {
        if textures.count > shared.count { textures.removeLast(textures.count - shared.count) }
        for (i, texture) in shared.enumerated() {
            if i == textures.count { textures.append((texture, RasterTexture3D(sharing: texture))) }
            if textures[i].shared !== texture { textures[i] = (texture, RasterTexture3D(sharing: texture)) }
        }
        return textures.map(\.own)
    }

    @inline(__always)
    static func put(_ color: SIMD4<UInt8>, _ pixels: inout [UInt8], _ at: Int) {
        pixels[at] = color.x
        pixels[at + 1] = color.y
        pixels[at + 2] = color.z
        pixels[at + 3] = color.w
    }

    @inline(__always)
    private static func firstAfter(_ crossing: SIMD4<Double>, _ low: Double, _ high: Double) -> SIMD4<Int32> {
        let least = SIMD4(repeating: low), most = SIMD4(repeating: high)
        let above = least.replacing(with: crossing, where: crossing .> least), x = most.replacing(with: above, where: above .< most)
        let near = x + wholeDoubles, next = near.replacing(with: near + 1, where: near - wholeDoubles .< x)
        return SIMD4(Int32(truncatingIfNeeded: next.x.bitPattern), Int32(truncatingIfNeeded: next.y.bitPattern),
                     Int32(truncatingIfNeeded: next.z.bitPattern), Int32(truncatingIfNeeded: next.w.bitPattern))
    }

    @inline(__always)
    private static func narrow(_ edge: RasterEdge3D, _ lines: SIMD4<Double>, _ from: inout SIMD4<Double>, _ to: inout SIMD4<Double>) {
        let value = edge.start + edge.slope * lines, crossing = value - SIMD4(0.375, 0.875, 0.125, 0.625)
        switch edge.side {
        case .left: from.replace(with: crossing, where: crossing .> from)
        case .right: to.replace(with: crossing, where: crossing .< to)
        case .open: to.replace(with: -.infinity, where: value .<= 0)
        case .closed: to.replace(with: -.infinity, where: value .< 0)
        }
    }

    @inline(__always)
    static func rows(_ t: RasterTriangle3D, top: Int, bottom: Int) -> Range<Int> {
        let first = max(top, Int(t.minY))
        return first..<max(first, min(bottom, Int(t.maxY) + 1))
    }

    @inline(__always)
    static func span(_ t: RasterTriangle3D, _ y: Int) -> (from: SIMD4<Int32>, to: SIMD4<Int32>, depth: SIMD4<Float>) {
        let low = Double(t.minX), high = Double(t.maxX) + 1, lines = Double(y) + SIMD4(0.125, 0.375, 0.625, 0.875)
        let spread = samplesX * t.depth.y + samplesY * t.depth.z
        var left = SIMD4(repeating: low), right = SIMD4(repeating: high)
        narrow(t.edges.0, lines, &left, &right)
        narrow(t.edges.1, lines, &left, &right)
        narrow(t.edges.2, lines, &left, &right)
        return (firstAfter(left, low, high), firstAfter(right, low, high) &- 1, spread + (t.depth.x + t.depth.z * Float(y - Int(t.minY))))
    }

    @inline(__always)
    static func average(_ colors: SIMD4<UInt32>) -> UInt32 {
        guard any(colors .!= colors.x) else { return colors.x }
        let redBlue = (colors & 0x00FF_00FF).wrappedSum() &+ 0x0002_0002, greenAlpha = (colors &>> 8 & 0x00FF_00FF).wrappedSum() &+ 0x0002_0002
        return redBlue >> 2 & 0x00FF_00FF | greenAlpha << 6 & 0xFF00_FF00
    }

    @inline(__always)
    static func packed(_ color: SIMD4<UInt8>) -> UInt32 {
        UInt32(color.x) | UInt32(color.y) << 8 | UInt32(color.z) << 16 | UInt32(color.w) << 24
    }

    @inline(__always)
    static func unpacked(_ color: UInt32) -> SIMD4<UInt8> {
        SIMD4(UInt8(truncatingIfNeeded: color), UInt8(truncatingIfNeeded: color >> 8), UInt8(truncatingIfNeeded: color >> 16), UInt8(truncatingIfNeeded: color >> 24))
    }

    @inline(__always)
    static func bytes(_ color: F4) -> SIMD4<UInt8> {
        func byte(_ part: Float) -> UInt8 { UInt8((part > 0 ? min(part, 1) : 0) * 255 + 0.5) }
        return SIMD4(byte(color.x), byte(color.y), byte(color.z), 255)
    }
}
