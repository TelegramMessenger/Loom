import LoomSIMD

struct RasterQuad3D {
    var x: F4
    var y: F4
    var z: F4

    @inline(__always)
    init(_ x: F4, _ y: F4, _ z: F4) { (self.x, self.y, self.z) = (x, y, z) }

    @inline(__always)
    init(_ v: F4) { self.init(F4(repeating: v.x), F4(repeating: v.y), F4(repeating: v.z)) }

    @inline(never)
    init(_ a: F3, _ b: F3, _ c: F3, shares: RasterQuad3D) {
        self.init(shares.mixed(a.x, b.x, c.x), shares.mixed(a.y, b.y, c.y), shares.mixed(a.z, b.z, c.z))
    }

    @inline(__always)
    func mixed(_ a: Float, _ b: Float, _ c: Float) -> F4 { x * F4(repeating: a) + y * F4(repeating: b) + z * F4(repeating: c) }

    @inline(__always)
    subscript(i: Int) -> F3 { F3(x[i], y[i], z[i]) }

    @inline(__always)
    var first: F4 { F4(x.x, y.x, z.x, 0) }

    @inline(__always)
    static func + (a: Self, b: Self) -> Self { Self(a.x + b.x, a.y + b.y, a.z + b.z) }

    @inline(__always)
    static func - (a: Self, b: Self) -> Self { Self(a.x - b.x, a.y - b.y, a.z - b.z) }

    @inline(__always)
    static func * (a: Self, b: Self) -> Self { Self(a.x * b.x, a.y * b.y, a.z * b.z) }

    @inline(__always)
    static func * (a: Self, b: F4) -> Self { Self(a.x * b, a.y * b, a.z * b) }

    @inline(__always)
    static func / (a: Self, b: F4) -> Self { Self(a.x / b, a.y / b, a.z / b) }

    @inline(__always)
    static prefix func - (a: Self) -> Self { Self(-a.x, -a.y, -a.z) }

    @inline(__always)
    func dot(_ other: Self) -> F4 { x * other.x + y * other.y + z * other.z }

    @inline(__always)
    func lower(_ other: Self) -> Self { Self(pointwiseMin(x, other.x), pointwiseMin(y, other.y), pointwiseMin(z, other.z)) }

    @inline(__always)
    func higher(_ other: Self) -> Self { Self(pointwiseMax(x, other.x), pointwiseMax(y, other.y), pointwiseMax(z, other.z)) }

    @inline(never)
    var unit: Self {
        let squared = dot(self)
        return self / F4(repeating: 1).replacing(with: squared.squareRoot(), where: squared .> 0)
    }
}
