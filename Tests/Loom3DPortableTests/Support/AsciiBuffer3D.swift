@testable import Loom3D
import LoomSIMD

struct AsciiBuffer3D {
    static let clear = SIMD4<UInt8>(255, 0, 0, 128)
    var depth: [Float] = []
    var info: [SIMD4<UInt8>] = []
    var owner: [UInt32] = []

    var bytes: Int { (depth.capacity + info.capacity + owner.capacity) * 4 }

    mutating func resize(area: Int, bands: Int) {
        if owner.count != area { owner = Array(repeating: 0, count: area) }
        if depth.count != area * bands {
            depth = Array(repeating: 1, count: area * bands)
            info = Array(repeating: Self.clear, count: area * bands)
        }
    }

    mutating func clear(_ start: Int, count: Int) {
        for i in start..<start + count { depth[i] = 1 }
        for i in 0..<count { owner[i] = 0 }
    }

    @inline(__always)
    static func sample(_ surface: RasterSurface3D, eye: F4, world: F4, normal: F4) -> SIMD4<UInt8> {
        RasterLane3D.unpacked(sample(surface, eye: eye, world: RasterQuad3D(world), normal: RasterQuad3D(normal)).x)
    }

    @inline(__always)
    static func sample(_ surface: RasterSurface3D, eye: F4, world: RasterQuad3D, normal: RasterQuad3D) -> SIMD4<UInt32> {
        @inline(__always)
        func byte(_ part: F4) -> SIMD4<UInt32> {
            let near = F4.zero.replacing(with: part.replacing(with: 1, where: part .> 1), where: part .> 0) * 255 + 0x1p23
            return SIMD4(near.x.bitPattern, near.y.bitPattern, near.z.bitPattern, near.w.bitPattern) & 255
        }
        let offset = RasterQuad3D(eye) - world, distance = offset.dot(offset).squareRoot()
        let squared = normal.dot(normal), least = F4(repeating: 1e-8)
        let n = normal / squared.replacing(with: least, where: least .>= squared).squareRoot()
        let facing = n.dot(RasterQuad3D(F4(0.36, 0.8, 0.48, 0))) * 0.5 + 0.5
        return byte(distance / (distance + 8)) | UInt32(surface.asciiStyle) << 8 | UInt32(surface.asciiSet) << 16 | byte(facing) &<< 24
    }
}
