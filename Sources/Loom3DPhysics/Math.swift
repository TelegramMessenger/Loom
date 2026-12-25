import Foundation
import LoomSIMD
import LoomWorkers

public typealias V3 = SIMD3<Float>
public typealias Quat = simd_quatf
typealias M3 = simd_float3x3

let p3LinearSlop: Float = 0.005
let p3SpeculativeDistance: Float = 4 * p3LinearSlop
let p3AABBMargin: Float = 0.1
let p3Huge: Float = 1e18

@inline(__always) func dot3(_ a: V3, _ b: V3) -> Float { simd_dot(a, b) }
@inline(__always) func cross3(_ a: V3, _ b: V3) -> V3 { simd_cross(a, b) }
@inline(__always) func len3(_ a: V3) -> Float { simd_length(a) }
@inline(__always) func lenSq3(_ a: V3) -> Float { simd_length_squared(a) }
@inline(__always) func vmin3(_ a: V3, _ b: V3) -> V3 { simd_min(a, b) }
@inline(__always) func vmax3(_ a: V3, _ b: V3) -> V3 { simd_max(a, b) }

@inline(__always) func norm3(_ v: V3) -> V3 {
    let l = simd_length(v)
    return l < 1e-12 ? V3(0, 0, 0) : v / l
}

@inline(__always) func p3Rotation(_ rotation: Quat) -> Quat {
    let length = simd_length(rotation.vector)
    return length > 1e-6 ? Quat(vector: rotation.vector / length) : p3Identity
}

@inline(__always) func rotate(_ q: Quat, _ v: V3) -> V3 {
    let u = q.imag
    let t = 2 * simd_cross(u, v)
    return v + q.real * t + simd_cross(u, t)
}

@inline(__always) func invRotate(_ q: Quat, _ v: V3) -> V3 {
    let u = -q.imag
    let t = 2 * simd_cross(u, v)
    return v + q.real * t + simd_cross(u, t)
}

@inline(__always) func anyPerpendicular(_ n: V3) -> V3 {
    let a = abs(n.x) < 0.57735 ? V3(1, 0, 0) : (abs(n.y) < 0.57735 ? V3(0, 1, 0) : V3(0, 0, 1))
    return simd_normalize(simd_cross(n, a))
}

@inline(__always) func tangentBasis(_ n: V3) -> (V3, V3) {
    let t1 = anyPerpendicular(n)
    return (t1, simd_cross(n, t1))
}

@inline(__always) func integrateQuat(_ q: Quat, _ w: V3, _ h: Float) -> Quat {
    let dq = Quat(ix: w.x, iy: w.y, iz: w.z, r: 0) * q
    let r = Quat(vector: q.vector + 0.5 * h * dq.vector)
    return simd_normalize(r)
}

@inline(__always) func quatAxisAngle(_ q: Quat) -> V3 {
    var v = q.vector
    if v.w < 0 { v = -v }
    let s = simd_length(V3(v.x, v.y, v.z))
    if s < 1e-7 { return 2 * V3(v.x, v.y, v.z) }
    let angle = 2 * atan2(s, v.w)
    return V3(v.x, v.y, v.z) * (angle / s)
}

@inline(__always) func worldInertia(_ q: Quat, _ local: M3) -> M3 {
    let r = M3(q)
    return r * local * r.transpose
}

public struct P3Transform: Equatable {
    public var p: V3
    public var q: Quat
    public init(p: V3 = .zero, q: Quat = Quat(ix: 0, iy: 0, iz: 0, r: 1)) { self.p = p; self.q = q }
    @inline(__always) func apply(_ v: V3) -> V3 { p + rotate(q, v) }
    @inline(__always) func invApply(_ v: V3) -> V3 { invRotate(q, v - p) }
    @inline(__always) func mul(_ b: P3Transform) -> P3Transform { P3Transform(p: apply(b.p), q: q * b.q) }
    @inline(__always) func invMul(_ b: P3Transform) -> P3Transform { P3Transform(p: invRotate(q, b.p - p), q: q.conjugate * b.q) }
}

let p3Identity = Quat(ix: 0, iy: 0, iz: 0, r: 1)

public struct P3AABB: Equatable, BoundingBox {
    public var lower: V3
    public var upper: V3
    public init(lower: V3, upper: V3) { self.lower = lower; self.upper = upper }
    @usableFromInline @inline(__always) package func overlaps(_ b: P3AABB) -> Bool {
        let a = simd_max(lower, b.lower), c = simd_min(upper, b.upper)
        return a.x <= c.x && a.y <= c.y && a.z <= c.z
    }
    @usableFromInline @inline(__always) package func contains(_ b: P3AABB) -> Bool {
        lower.x <= b.lower.x && lower.y <= b.lower.y && lower.z <= b.lower.z && b.upper.x <= upper.x && b.upper.y <= upper.y && b.upper.z <= upper.z
    }
    @usableFromInline @inline(__always) package func union(_ b: P3AABB) -> P3AABB { P3AABB(lower: simd_min(lower, b.lower), upper: simd_max(upper, b.upper)) }
    @usableFromInline @inline(__always) package var cost: Float {
        let d = upper - lower
        return 2 * (d.x * d.y + d.y * d.z + d.z * d.x)
    }
    @inline(__always) func inflated(_ m: Float) -> P3AABB { P3AABB(lower: lower - V3(repeating: m), upper: upper + V3(repeating: m)) }
    @inline(__always) var center: V3 { (lower + upper) * 0.5 }
    @inline(__always) var extents: V3 { (upper - lower) * 0.5 }
}

typealias P3Buffer = WorldBuffer
typealias P3Softness = ContactSoftness

struct P3PairMap {
    private var keys: [UInt64]
    private var values: [Int32]
    private var mask: Int
    private(set) var count = 0
    static let empty = UInt64.max

    init(capacity: Int = 256) {
        var n = 16
        while n < capacity * 2 { n <<= 1 }
        keys = Array(repeating: P3PairMap.empty, count: n)
        values = Array(repeating: -1, count: n)
        mask = n - 1
    }

    var bytes: Int { (mask + 1) * 12 }

    @inline(__always) static func hash(_ k: UInt64) -> Int {
        var x = k &* 0x9E37_79B9_7F4A_7C15
        x ^= x >> 29
        return Int(truncatingIfNeeded: x)
    }

    @inline(__always) func find(_ k: UInt64) -> Int32 {
        var i = P3PairMap.hash(k) & mask
        while true {
            let s = keys[i]
            if s == k { return values[i] }
            if s == P3PairMap.empty { return -1 }
            i = (i + 1) & mask
        }
    }

    mutating func insert(_ k: UInt64, _ v: Int32) {
        if (count + 1) * 2 > mask + 1 { rehash((mask + 1) * 2) }
        var i = P3PairMap.hash(k) & mask
        while keys[i] != P3PairMap.empty && keys[i] != k { i = (i + 1) & mask }
        if keys[i] == P3PairMap.empty { count += 1 }
        keys[i] = k
        values[i] = v
    }

    @inline(__always) mutating func update(_ k: UInt64, _ v: Int32) {
        var i = P3PairMap.hash(k) & mask
        while keys[i] != k {
            if keys[i] == P3PairMap.empty { return }
            i = (i + 1) & mask
        }
        values[i] = v
    }

    mutating func remove(_ k: UInt64) {
        var i = P3PairMap.hash(k) & mask
        while keys[i] != k {
            if keys[i] == P3PairMap.empty { return }
            i = (i + 1) & mask
        }
        count -= 1
        var j = i
        while true {
            j = (j + 1) & mask
            if keys[j] == P3PairMap.empty { break }
            let home = P3PairMap.hash(keys[j]) & mask
            let between = i <= j ? (i < home && home <= j) : (i < home || home <= j)
            if between { continue }
            keys[i] = keys[j]
            values[i] = values[j]
            i = j
        }
        keys[i] = P3PairMap.empty
        values[i] = -1
    }

    private mutating func rehash(_ n: Int) {
        let oldKeys = keys, oldValues = values, oldSize = mask + 1
        keys = Array(repeating: P3PairMap.empty, count: n)
        values = Array(repeating: -1, count: n)
        mask = n - 1
        count = 0
        for i in 0..<oldSize where oldKeys[i] != P3PairMap.empty { insert(oldKeys[i], oldValues[i]) }
    }
}

@inline(__always) func pairKey(_ a: Int32, _ b: Int32) -> UInt64 {
    a < b ? UInt64(UInt32(a)) << 32 | UInt64(UInt32(b)) : UInt64(UInt32(b)) << 32 | UInt64(UInt32(a))
}
