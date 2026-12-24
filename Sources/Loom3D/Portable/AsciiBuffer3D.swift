import LoomSIMD

struct AsciiNodeSets {
    static let defaults = F4(1, 0, 0, 1)
    static let capacity = 8
    private(set) var sets: [F4] = [AsciiNodeSets.defaults]
    private(set) var tints: [F4] = [.zero]

    private mutating func index(_ key: F4, tint: F4) -> UInt8 {
        guard key != Self.defaults || tint != .zero else { return 0 }
        for i in sets.indices where sets[i] == key && tints[i] == tint { return UInt8(i) }
        guard sets.count < Self.capacity else { return 0 }
        sets.append(key)
        tints.append(tint)
        return UInt8(sets.count - 1)
    }

    mutating func index(_ node: Node3D) -> UInt8 {
        let key = F4(node.asciiExposure, node.asciiFill, node.asciiEdges ? 0 : 1, node.asciiDetail)
        if key == Self.defaults && node.asciiTint.w == 0 { return 0 }
        return index(key, tint: node.asciiTint)
    }

    mutating func bits(_ key: F4, tint: F4 = .zero) -> UInt32 {
        let i = UInt32(index(key, tint: tint))
        return (i & 3) << 26 | (i >> 2) << 31
    }

    mutating func reset() {
        sets = [Self.defaults]
        tints = [.zero]
    }

    mutating func pad() {
        while sets.count < Self.capacity {
            sets.append(Self.defaults)
            tints.append(.zero)
        }
    }
}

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
