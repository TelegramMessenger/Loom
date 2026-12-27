import LoomSIMD

enum P3BodyFlags {
    static let alive: UInt32 = 1
    static let awake: UInt32 = 2
    static let bullet: UInt32 = 4
    static let fixedRotation: UInt32 = 8
    static let sleepEnabled: UInt32 = 32
    static let dynamic: UInt32 = 64
    static let kinematic: UInt32 = 128
}

enum P3ShapeFlags {
    static let alive: UInt8 = 1
    static let sensor: UInt8 = 2
    static let events: UInt8 = 4
    static let moved: UInt8 = 8
}

enum P3ContactFlags {
    static let touching: UInt8 = 1
    static let sensor: UInt8 = 2
    static let events: UInt8 = 4
}

struct P3Indexable<Element> {
    let items: [Element]

    var count: Int { items.count }

    subscript(_ index: Int) -> Element { items[index] }
    subscript(_ index: Int32) -> Element { items[Int(index)] }
}

struct P3BodyState {
    var v4 = SIMD4<Float>(0, 0, 0, 1)
    var w4 = SIMD4<Float>()

    var v: V3 {
        @inline(__always) get { V3(v4.x, v4.y, v4.z) }
        @inline(__always) set { v4 = SIMD4(newValue.x, newValue.y, newValue.z, v4.w) }
    }

    var w: V3 {
        @inline(__always) get { V3(w4.x, w4.y, w4.z) }
        @inline(__always) set { w4 = SIMD4(newValue.x, newValue.y, newValue.z, 0) }
    }

    var flags: UInt32 {
        @inline(__always) get { v4.w.bitPattern & 0x7F_FFFF }
        @inline(__always) set { v4.w = Float(bitPattern: 0x3F80_0000 | newValue) }
    }
}

struct P3BodySim {
    var c: V3 = .zero
    var q: Quat = p3Identity
    var c0: V3 = .zero
    var localCenter: V3 = .zero
    var invInertiaLocal = M3(0)
    var mass: Float = 0
    var invMass: Float = 0
    var sleepTime: Float = 0
    var minExtent: Float = 0
    var maxExtent: Float = 0
    var type: P3BodyType = .static
    var firstShape: Int32 = -1
}

struct P3ShapeData {
    var next: Int32
    var kind: P3ShapeKind
    var flags: UInt8
    var poly: Int32
    var density: Float
    var fat: P3AABB
    var worldTransform: P3Transform
    var tight: P3AABB
}

struct P3Face {
    var first: Int32
    var count: Int32
}

struct P3Edge {
    var v1: Int32
    var v2: Int32
    var f1: Int32
    var f2: Int32
}

struct P3PolyData {
    var vStart: Int32
    var vCount: Int32
    var planeStart: Int32
    var fCount: Int32
    var faceStart: Int32
    var eStart: Int32
    var eCount: Int32
    var flat: Bool
    var isBox: Bool
    var centerAndRadius: SIMD4<Float>
    var polyIndex: Int32

    var centroid: V3 { V3(centerAndRadius.x, centerAndRadius.y, centerAndRadius.z) }
}

struct P3ManifoldPoint {
    var anchorB: V3 = .zero
    var separation: Float = 0
    var normalImpulse: Float = 0
    var id: UInt32 = 0
}

struct P3Manifold {
    var points: [P3ManifoldPoint] = []
    var count: Int32 = 0

    @inline(__always) func point(_ i: Int) -> P3ManifoldPoint {
        i >= 0 && i < points.count ? points[i] : P3ManifoldPoint()
    }
}

struct P3Contact {
    var shapeA: Int32
    var shapeB: Int32
    var bodyA: Int32
    var bodyB: Int32
    var flags: UInt8
    var manifold: P3Manifold
}

struct P3Joint {
    var alive: Bool
    var bodyA: Int32
    var bodyB: Int32
    var motorEnabled: Bool
}

struct P3JointBundle {
    var joint: SIMD4<Int32>
    var lanes: Int32
}

struct P3HeightfieldBounds {
    var bounds: P3AABB
}

struct P3ContactEnds {
    unowned let world: P3World

    func contacts(of body: Int32, limit: Int) -> [Int32]? {
        guard limit >= 0 else { return nil }
        let wireLimit: UInt32 = limit == Int.max ? UInt32.max : UInt32(min(limit, Int(UInt32.max - 1)))
        let len = world.execScratch { w in
            w.u8(P3WireOp.contactEndsContacts)
            w.i32(body)
            w.u32(wireLimit)
        }
        guard len >= 5 else { return nil }
        var r = P3WireReader(world.scratchOut, start: 4, end: len)
        guard r.bool() else { return nil }
        let n = Int(r.u32())
        var out: [Int32] = []
        out.reserveCapacity(n)
        for _ in 0..<n { out.append(r.i32()) }
        return out
    }
}

struct P3Islands {
    unowned let world: P3World

    subscript(_ body: Int32) -> Int32 {
        get {
            let parents = world.inspect().islandParents
            return body >= 0 && Int(body) < parents.count ? parents[Int(body)] : -1
        }
        nonmutating set {
            world.queueVoid { w in
                w.u8(P3WireOp.mutateTestState)
                w.u8(1)
                w.i32(body)
                w.i32(newValue)
            }
        }
    }
}

struct P3WorldInspection {
    var sims: [P3BodySim]
    var states: [P3BodyState]
    var shapes: [P3ShapeData]
    var polys: [P3PolyData]
    var polyVerts: [V3]
    var polyPlanes: [SIMD4<Float>]
    var contacts: [P3Contact]
    var joints: [P3Joint]
    var jointBundles: [P3JointBundle]
    var awake: [Int32]
    var fast: [Int32]
    var moveBuffer: [Int32]
    var solvedContacts: [Int32]
    var listsContacts: Bool
    var islandParents: [Int32]
    var heightfields: [P3HeightfieldBounds?]
}

struct P3GeometryRows {
    let world: P3World

    func view(_ d: P3PolyData) -> P3PolyView {
        P3PolyView(world: world, polyIndex: d.polyIndex)
    }
}

struct P3PolyView {
    let world: P3World
    let polyIndex: Int32
}

struct P3MassData {
    var mass: Float
    var center: V3
    var inertia: M3
}

struct P3HullBuild {
    var verts: [V3]
    var faces: [P3Face]
    var faceVerts: [Int32]
    var planes: [SIMD4<Float>]
    var edges: [P3Edge]
    var isClosed: Bool {
        verts.count + faces.count == edges.count + 2 && edges.allSatisfy { $0.f1 != $0.f2 }
    }
}

enum P3HullBuilder {
    static var boxEdgeDirections: SIMD3<Int> { SIMD3(0, 1, 8) }

    static func box(_ h: V3) -> P3HullBuild {
        var w = P3WireWriter(capacity: 16)
        w.u8(P3WireOp.statelessHullBox)
        w.v3(h)
        let (out, len) = P3FFI.statelessExec(w.bytes)
        guard len > 0 else {
            return P3HullBuild(verts: [], faces: [], faceVerts: [], planes: [], edges: [])
        }
        var r = P3WireReader(out, end: len)
        return r.hullBuild()
    }

    static func hull(_ input: [V3]) -> P3HullBuild? {
        var w = P3WireWriter(capacity: 5 + input.count * 12)
        w.u8(P3WireOp.statelessHullBuild)
        w.u32(UInt32(input.count))
        for p in input { w.v3(p) }
        let (out, len) = P3FFI.statelessExec(w.bytes)
        guard len >= 1 else { return nil }
        var r = P3WireReader(out, end: len)
        guard r.bool() else { return nil }
        _ = r.bool()
        return r.hullBuild()
    }

    static func mass(verts: ContiguousArray<V3>, _ corners: Range<Int>, faces: ContiguousArray<P3Face>, _ sides: Range<Int>, faceVerts: ContiguousArray<Int32>, density: Float) -> P3MassData {
        var w = P3WireWriter(capacity: 64 + corners.count * 12 + sides.count * 8 + faceVerts.count * 4)
        w.u8(P3WireOp.statelessHullMass)
        w.u32(UInt32(corners.count))
        for i in corners { w.v3(verts[i]) }
        w.u32(UInt32(sides.count))
        for i in sides {
            w.i32(faces[i].first)
            w.i32(faces[i].count)
        }
        w.u32(UInt32(faceVerts.count))
        for fv in faceVerts { w.i32(fv) }
        w.f32(density)
        let (out, len) = P3FFI.statelessExec(w.bytes)
        guard len >= 52 else { return P3MassData(mass: 0, center: .zero, inertia: M3(0)) }
        var r = P3WireReader(out, end: len)
        return r.massData()
    }
}

struct P3HullWrap {
    init?(_ pts: ContiguousArray<V3>, _ lanes: P3HullLanes, within depth: Float, _ tolerance: Float) {
        _ = lanes
        var w = P3WireWriter(capacity: 13 + pts.count * 12)
        w.u8(P3WireOp.statelessHullWrapCheck)
        w.u32(UInt32(pts.count))
        for p in pts { w.v3(p) }
        w.f32(depth)
        w.f32(tolerance)
        let (out, len) = P3FFI.statelessExec(w.bytes, initialCapacity: 64)
        guard len >= 1 else { return nil }
        var r = P3WireReader(out, end: len)
        guard r.bool() else { return nil }
    }
}

enum P3Mass {
    static func box(_ h: V3, density: Float) -> P3MassData {
        var w = P3WireWriter(capacity: 20)
        w.u8(P3WireOp.statelessMassOp)
        w.u8(1)
        w.v3(h)
        w.f32(density)
        let (out, len) = P3FFI.statelessExec(w.bytes, initialCapacity: 64)
        guard len >= 52 else { return P3MassData(mass: 0, center: .zero, inertia: M3(0)) }
        var r = P3WireReader(out, end: len)
        return r.massData()
    }

    static func shift(_ inertia: M3, mass: Float, offset d: V3) -> M3 {
        var w = P3WireWriter(capacity: 64)
        w.u8(P3WireOp.statelessMassOp)
        w.u8(2)
        w.m3(inertia)
        w.f32(mass)
        w.v3(d)
        let (out, len) = P3FFI.statelessExec(w.bytes, initialCapacity: 64)
        guard len >= 36 else { return M3(0) }
        var r = P3WireReader(out, end: len)
        return r.m3()
    }
}

struct P3Rows<Element> {
    let values: ContiguousArray<Element>
    let start: Int

    init(_ values: ContiguousArray<Element>, from start: Int32 = 0) {
        self.values = values
        self.start = Int(start)
    }

    subscript(_ index: Int) -> Element { values[start + index] }
}

struct P3HullLanes {
    private var verts: [V3] = []

    init() {}

    mutating func load(_ verts: P3Rows<V3>, _ vertices: Int) {
        self.verts.removeAll(keepingCapacity: true)
        for i in 0..<vertices { self.verts.append(verts[i]) }
    }

    mutating func load(_ verts: P3Rows<V3>, _ vertices: Int, _ xf: P3Transform, _ out: inout ContiguousArray<V3>) {
        var w = P3WireWriter(capacity: 34 + vertices * 12)
        w.u8(P3WireOp.statelessHullLanesOp)
        w.u8(7)
        w.u32(UInt32(vertices))
        for i in 0..<vertices { w.v3(verts[i]) }
        w.transform(xf)
        let (buf, len) = P3FFI.statelessExec(w.bytes)
        var r = P3WireReader(buf, end: len)
        let n = Int(r.u32())
        self.verts.removeAll(keepingCapacity: true)
        for i in 0..<n {
            let v = r.v3()
            self.verts.append(v)
            if i < out.count { out[i] = v }
        }
    }

    private func writeHeader(_ w: inout P3WireWriter, subop: UInt8) {
        w.u8(P3WireOp.statelessHullLanesOp)
        w.u8(subop)
        w.u32(UInt32(verts.count))
        for v in verts { w.v3(v) }
    }

    func bounds(_ xf: P3Transform, along direction: V3) -> (lower: V3, upper: V3, near: Float, far: Float) {
        var w = P3WireWriter(capacity: 64 + verts.count * 12)
        writeHeader(&w, subop: 1)
        w.transform(xf)
        w.v3(direction)
        let (buf, len) = P3FFI.statelessExec(w.bytes, initialCapacity: 64)
        var r = P3WireReader(buf, end: len)
        return (r.v3(), r.v3(), r.f32(), r.f32())
    }

    func corner(_ n: V3, at height: Float) -> V3 {
        var w = P3WireWriter(capacity: 32 + verts.count * 12)
        writeHeader(&w, subop: 2)
        w.v3(n)
        w.f32(height)
        let (buf, len) = P3FFI.statelessExec(w.bytes, initialCapacity: 64)
        var r = P3WireReader(buf, end: len)
        return r.v3()
    }

    func sides(of normal: V3, _ offset: Float, _ tolerance: Float) -> (above: Bool, below: Bool) {
        var w = P3WireWriter(capacity: 32 + verts.count * 12)
        writeHeader(&w, subop: 3)
        w.v3(normal)
        w.f32(offset)
        w.f32(tolerance)
        let (buf, len) = P3FFI.statelessExec(w.bytes, initialCapacity: 64)
        var r = P3WireReader(buf, end: len)
        return (r.bool(), r.bool())
    }

    func lowest(_ n: V3) -> Float {
        var w = P3WireWriter(capacity: 24 + verts.count * 12)
        writeHeader(&w, subop: 4)
        w.v3(n)
        let (buf, len) = P3FFI.statelessExec(w.bytes, initialCapacity: 64)
        var r = P3WireReader(buf, end: len)
        return r.f32()
    }

    func interval(_ n: V3) -> (low: Float, high: Float) {
        var w = P3WireWriter(capacity: 24 + verts.count * 12)
        writeHeader(&w, subop: 5)
        w.v3(n)
        let (buf, len) = P3FFI.statelessExec(w.bytes, initialCapacity: 64)
        var r = P3WireReader(buf, end: len)
        return (r.f32(), r.f32())
    }

    static func lowest(_ verts: P3Rows<V3>, _ vertices: Int, _ xf: P3Transform, _ n: V3) -> Float {
        var w = P3WireWriter(capacity: 56 + vertices * 12)
        w.u8(P3WireOp.statelessHullLanesOp)
        w.u8(6)
        w.u32(UInt32(vertices))
        for i in 0..<vertices { w.v3(verts[i]) }
        w.transform(xf)
        w.v3(n)
        let (buf, len) = P3FFI.statelessExec(w.bytes, initialCapacity: 64)
        var r = P3WireReader(buf, end: len)
        return r.f32()
    }

    static func lowest(_ verts: P3Rows<V3>, _ vertices: Int, _ n: V3) -> Float {
        var w = P3WireWriter(capacity: 24 + vertices * 12)
        w.u8(P3WireOp.statelessHullLanesOp)
        w.u8(8)
        w.u32(UInt32(vertices))
        for i in 0..<vertices { w.v3(verts[i]) }
        w.v3(n)
        let (buf, len) = P3FFI.statelessExec(w.bytes, initialCapacity: 64)
        var r = P3WireReader(buf, end: len)
        return r.f32()
    }
}

struct P3TriangleLanes {
    var a: V3
    var b: V3
    var c: V3

    init() {
        a = .zero
        b = .zero
        c = .zero
    }

    init(_ a: V3, _ b: V3, _ c: V3) {
        self.a = a
        self.b = b
        self.c = c
    }
}

struct P3HullSweep {
    weak var world: P3World?
    var polyIndex: Int32 = -1
}

struct P3SatCache {
    var feature: UInt32 = 0
    var pose = P3Transform()
}

struct P3ClipVertex {
    var p: V3
    var key: UInt32
    var sep: Float = 0
}

struct P3PendingTriangle {
    var a: V3
    var b: V3
    var c: V3
    var front: SIMD4<Float>
    var xf: P3Transform
}

struct P3Scratch {
    var terrainPoints = ContiguousArray<P3ClipVertex>(repeating: P3ClipVertex(p: .zero, key: 0), count: 32)
    var sweep = P3HullSweep()
    var pendingTri: P3PendingTriangle?

    mutating func load(_ hull: P3PolyData, _ rows: P3GeometryRows) {
        sweep.world = rows.world
        sweep.polyIndex = hull.polyIndex
    }

    mutating func transformTriangle(_ a: V3, _ b: V3, _ c: V3, _ front: SIMD4<Float>, _ xf: P3Transform) {
        pendingTri = P3PendingTriangle(a: a, b: b, c: c, front: front, xf: xf)
    }
}

struct P3LocalPoint {
    var p: V3
    var separation: Float
    var id: UInt32
}

struct P3LocalManifold {
    var normal = V3.zero
    var p0 = P3LocalPoint(p: .zero, separation: 0, id: 0)
    var p1 = P3LocalPoint(p: .zero, separation: 0, id: 0)
    var p2 = P3LocalPoint(p: .zero, separation: 0, id: 0)
    var p3 = P3LocalPoint(p: .zero, separation: 0, id: 0)
    var count = 0

    mutating func add(_ p: V3, _ s: Float, _ id: UInt32) {
        let x = P3LocalPoint(p: p, separation: s, id: id)
        switch count {
        case 0: p0 = x
        case 1: p1 = x
        case 2: p2 = x
        case 3: p3 = x
        default: return
        }
        count += 1
    }

    var lowest: Float {
        var s = Float.infinity
        for i in 0..<count { s = min(s, point(i).separation) }
        return s
    }

    func point(_ i: Int) -> P3LocalPoint {
        switch i {
        case 0: return p0
        case 1: return p1
        case 2: return p2
        default: return p3
        }
    }
}

struct P3TerrainManifold {
    var deepest = Float.infinity
    var count = 0
    private var history: [(P3LocalManifold, UInt32, Bool)] = []

    mutating func add(_ m: P3LocalManifold, _ key: UInt32, round: Bool, _ points: inout ContiguousArray<P3ClipVertex>) {
        history.append((m, key, round))
        var w = P3WireWriter(capacity: 16 + history.count * 64)
        w.u8(P3WireOp.statelessTerrainManifoldBatch)
        w.u32(UInt32(history.count))
        for (manifold, k, rFlag) in history {
            w.localManifold(manifold)
            w.u32(k)
            w.bool(rFlag)
        }
        let (buf, len) = P3FFI.statelessExec(w.bytes)
        guard len >= 8 else { return }
        var r = P3WireReader(buf, end: len)
        deepest = r.f32()
        count = Int(r.u32())
        for i in 0..<count {
            let p = r.v3()
            let k = r.u32()
            let sep = r.f32()
            if i < points.count {
                points[i] = P3ClipVertex(p: p, key: k, sep: sep)
            }
        }
    }
}

enum P3Collide {
    static func polys(_ a: P3PolyData, _ b: P3PolyData, _ rows: P3GeometryRows, _ xf: P3Transform, _ scratch: inout P3Scratch, _ cache: inout P3SatCache, terrain: Bool = false) -> P3LocalManifold {
        let world = rows.world
        let len: Int
        if terrain, let tri = scratch.pendingTri {
            len = world.execScratch { w in
                w.u8(P3WireOp.transformTriangleAndCollide)
                w.v3(tri.a)
                w.v3(tri.b)
                w.v3(tri.c)
                w.f4(tri.front)
                w.transform(tri.xf)
                w.i32(a.polyIndex)
                w.transform(xf)
                w.u32(cache.feature)
                w.transform(cache.pose)
                w.bool(true)
            }
        } else {
            len = world.execScratch { w in
                w.u8(P3WireOp.collidePolys)
                w.i32(a.polyIndex)
                w.i32(b.polyIndex)
                w.transform(xf)
                w.u32(cache.feature)
                w.transform(cache.pose)
                w.bool(terrain)
            }
        }
        guard len >= 4 else { return P3LocalManifold() }
        var r = P3WireReader(world.scratchOut, start: 4, end: len)
        cache.feature = r.u32()
        cache.pose = r.transform()
        return r.localManifold()
    }

    static func segmentPoly(_ s0: V3, _ s1: V3, _ rA: Float, _ B: P3PolyView, _ xf: P3Transform, _ scratch: inout P3Scratch, terrain: Bool = false) -> P3LocalManifold {
        _ = scratch
        let world = B.world
        let len = world.execScratch { w in
            w.u8(P3WireOp.segmentPoly)
            w.v3(s0)
            w.v3(s1)
            w.f32(rA)
            w.i32(B.polyIndex)
            w.transform(xf)
            w.bool(terrain)
        }
        guard len >= 4 else { return P3LocalManifold() }
        var r = P3WireReader(world.scratchOut, start: 4, end: len)
        return r.localManifold()
    }

    static func triangleEdges(_ p: V3, _ q: V3, _ r: V3, _ center: V3, _ geometry: P3PolyData, _ faceSep: Float, _ triangle: P3TriangleLanes, _ hull: P3HullSweep) -> (sep: Float, axis: V3, i: Int, j: Int) {
        _ = triangle
        guard let world = hull.world else { return (-.infinity, .zero, -1, -1) }
        let len = world.execScratch { w in
            w.u8(P3WireOp.triangleEdges)
            w.v3(p)
            w.v3(q)
            w.v3(r)
            w.v3(center)
            w.i32(geometry.polyIndex)
            w.f32(faceSep)
        }
        guard len >= 28 else { return (-.infinity, .zero, -1, -1) }
        var rd = P3WireReader(world.scratchOut, start: 4, end: len)
        return (rd.f32(), rd.v3(), Int(rd.i32()), Int(rd.i32()))
    }
}

struct P3Proxy {
    enum Kind {
        case point(V3, Float)
        case segment(V3, V3, Float)
        case triangle(V3, V3, V3)
        case box(V3)
        case verts([V3], Float, Float, V3)
    }

    let kind: Kind

    var count: Int {
        switch kind {
        case .point: return 1
        case .segment: return 2
        case .triangle: return 3
        case .box: return 8
        case let .verts(vs, _, _, _): return vs.count
        }
    }

    var radius: Float {
        switch kind {
        case let .point(_, r), let .segment(_, _, r), let .verts(_, r, _, _): return r
        case .triangle, .box: return 0
        }
    }

    init(point: V3, radius: Float) { kind = .point(point, radius) }
    init(segment a: V3, _ b: V3, radius: Float) { kind = .segment(a, b, radius) }
    init(triangle a: V3, _ b: V3, _ c: V3) { kind = .triangle(a, b, c) }
    init(box halfExtents: V3) { kind = .box(halfExtents) }
    init(verts: P3Rows<V3>, count: Int, radius: Float, size: Float = 1, shift: V3 = .zero) {
        kind = .verts((0..<count).map { verts[$0] }, radius, size, shift)
    }

    func vertex(_ i: Int) -> V3 {
        switch kind {
        case let .point(p, _): return p
        case let .segment(a, b, _): return i == 0 ? a : b
        case let .triangle(a, b, c):
            switch i {
            case 0: return a
            case 2: return c
            default: return b
            }
        case let .box(h):
            return V3(i & 4 == 0 ? -h.x : h.x, i & 2 == 0 ? -h.y : h.y, i & 1 == 0 ? -h.z : h.z)
        case let .verts(vs, _, size, shift):
            return shift + size * vs[i]
        }
    }

    func support(_ d: V3) -> Int {
        var best = 0
        var bestValue = dot3(vertex(0), d)
        for i in 1..<count {
            let s = dot3(vertex(i), d)
            if s > bestValue {
                best = i
                bestValue = s
            }
        }
        return best
    }

    func encode(into w: inout P3WireWriter) {
        switch kind {
        case let .point(p, r):
            w.u8(0)
            w.v3(p)
            w.f32(r)
        case let .segment(a, b, r):
            w.u8(1)
            w.v3(a)
            w.v3(b)
            w.f32(r)
        case let .triangle(a, b, c):
            w.u8(2)
            w.v3(a)
            w.v3(b)
            w.v3(c)
        case let .box(h):
            w.u8(3)
            w.v3(h)
        case let .verts(vs, r, size, shift):
            w.u8(4)
            w.u32(UInt32(vs.count))
            for v in vs { w.v3(v) }
            w.f32(r)
            w.f32(size)
            w.v3(shift)
        }
    }
}

struct P3DistanceOutput {
    var pointA: V3
    var pointB: V3
    var normal: V3
    var distance: Float
    var overlap: Bool
    var iterations: Int
}

func p3Distance(_ A: P3Proxy, _ B: P3Proxy, _ xfB: P3Transform, maxIterations: Int = 24) -> P3DistanceOutput {
    _ = maxIterations
    var w = P3WireWriter(capacity: 128)
    w.u8(P3WireOp.statelessProxyDistance)
    A.encode(into: &w)
    B.encode(into: &w)
    w.transform(xfB)
    let (buf, len) = P3FFI.statelessExec(w.bytes, initialCapacity: 64)
    guard len >= 45 else {
        return P3DistanceOutput(pointA: .zero, pointB: .zero, normal: V3(0, 1, 0), distance: 0, overlap: false, iterations: 0)
    }
    var r = P3WireReader(buf, end: len)
    let overlap = r.bool()
    let distance = r.f32()
    let pointA = r.v3()
    let pointB = r.v3()
    let normal = r.v3()
    let iterations = Int(r.u32())
    return P3DistanceOutput(pointA: pointA, pointB: pointB, normal: normal, distance: distance, overlap: overlap, iterations: iterations)
}

struct P3SimplexVertex {
    var wA: V3
    var wB: V3
    var w: V3
    var a: Float
    var iA: Int32
    var iB: Int32
}

struct P3SimplexSupports {
    let a: SIMD4<Int32>
    let b: SIMD4<Int32>

    @inline(__always) func contains(_ iA: Int, _ iB: Int) -> Bool {
        any((a .== Int32(iA)) .& (b .== Int32(iB)))
    }
}

struct P3Simplex {
    var v0 = P3SimplexVertex(wA: .zero, wB: .zero, w: .zero, a: 1, iA: 0, iB: 0)
    var v1 = P3SimplexVertex(wA: .zero, wB: .zero, w: .zero, a: 0, iA: 0, iB: 0)
    var v2 = P3SimplexVertex(wA: .zero, wB: .zero, w: .zero, a: 0, iA: 0, iB: 0)
    var v3 = P3SimplexVertex(wA: .zero, wB: .zero, w: .zero, a: 0, iA: 0, iB: 0)
    var count = 0

    mutating func set(_ i: Int, _ v: P3SimplexVertex) {
        switch i {
        case 0: v0 = v
        case 1: v1 = v
        case 2: v2 = v
        default: v3 = v
        }
    }

    var supports: P3SimplexSupports {
        P3SimplexSupports(
            a: SIMD4(v0.iA, count > 1 ? v1.iA : -1, count > 2 ? v2.iA : -1, count > 3 ? v3.iA : -1),
            b: SIMD4(v0.iB, v1.iB, v2.iB, v3.iB)
        )
    }
}

struct P3TreePath {
    let from: V3
    let to: V3
    let extents: V3

    init(from start: V3, to end: V3, extents: V3 = .zero) {
        self.from = start
        self.to = end
        self.extents = extents
    }
}

struct P3Tree {
    private final class Storage {
        let handle: UInt64
        var root: Int32 = -1

        init() {
            var w = P3WireWriter(capacity: 8)
            w.u8(P3WireOp.statelessTreePathBatch)
            w.u8(1)
            let (buf, len) = P3FFI.statelessExec(w.bytes, initialCapacity: 16)
            var r = P3WireReader(buf, end: len)
            handle = len >= 8 ? r.u64() : 0
        }

        deinit {
            if handle != 0 {
                var w = P3WireWriter(capacity: 16)
                w.u8(P3WireOp.statelessTreePathBatch)
                w.u8(2)
                w.u64(handle)
                _ = P3FFI.statelessExec(w.bytes, initialCapacity: 16)
            }
        }
    }

    private let storage = Storage()
    var root: Int32 { storage.root }

    @discardableResult
    mutating func insert(_ bounds: P3AABB, data: Int32) -> Int32 {
        var w = P3WireWriter(capacity: 48)
        w.u8(P3WireOp.statelessTreePathBatch)
        w.u8(3)
        w.u64(storage.handle)
        w.aabb(bounds)
        w.i32(data)
        let (buf, len) = P3FFI.statelessExec(w.bytes, initialCapacity: 16)
        var r = P3WireReader(buf, end: len)
        let leaf = r.i32()
        storage.root = r.i32()
        return leaf
    }

    mutating func remove(_ leaf: Int32) {
        var w = P3WireWriter(capacity: 24)
        w.u8(P3WireOp.statelessTreePathBatch)
        w.u8(4)
        w.u64(storage.handle)
        w.i32(leaf)
        let (buf, len) = P3FFI.statelessExec(w.bytes, initialCapacity: 16)
        var r = P3WireReader(buf, end: len)
        storage.root = r.i32()
    }

    mutating func move(_ leaf: Int32, _ bounds: P3AABB) {
        var w = P3WireWriter(capacity: 48)
        w.u8(P3WireOp.statelessTreePathBatch)
        w.u8(5)
        w.u64(storage.handle)
        w.i32(leaf)
        w.aabb(bounds)
        let (buf, len) = P3FFI.statelessExec(w.bytes, initialCapacity: 16)
        var r = P3WireReader(buf, end: len)
        storage.root = r.i32()
    }

    mutating func enlarge(_ leaf: Int32, _ bounds: P3AABB) {
        var w = P3WireWriter(capacity: 48)
        w.u8(P3WireOp.statelessTreePathBatch)
        w.u8(6)
        w.u64(storage.handle)
        w.i32(leaf)
        w.aabb(bounds)
        let (buf, len) = P3FFI.statelessExec(w.bytes, initialCapacity: 16)
        var r = P3WireReader(buf, end: len)
        storage.root = r.i32()
    }

    mutating func rebuild() {
        var w = P3WireWriter(capacity: 16)
        w.u8(P3WireOp.statelessTreePathBatch)
        w.u8(7)
        w.u64(storage.handle)
        let (buf, len) = P3FFI.statelessExec(w.bytes, initialCapacity: 16)
        var r = P3WireReader(buf, end: len)
        storage.root = r.i32()
    }

    func visit(_ bounds: P3AABB, _ body: (Int32) -> Void) {
        var w = P3WireWriter(capacity: 40)
        w.u8(P3WireOp.statelessTreePathBatch)
        w.u8(9)
        w.u64(storage.handle)
        w.aabb(bounds)
        let (buf, len) = P3FFI.statelessExec(w.bytes)
        var r = P3WireReader(buf, end: len)
        let n = Int(r.u32())
        for _ in 0..<n { body(r.i32()) }
    }

    func next(_ i: inout Int32, crossing path: P3TreePath, before limit: Float) -> Int32? {
        var w = P3WireWriter(capacity: 64)
        w.u8(P3WireOp.statelessTreePathBatch)
        w.u8(10)
        w.u64(storage.handle)
        w.i32(i)
        w.v3(path.from)
        w.v3(path.to)
        w.v3(path.extents)
        w.f32(limit)
        let (buf, len) = P3FFI.statelessExec(w.bytes, initialCapacity: 16)
        guard len >= 5 else { i = -1; return nil }
        var r = P3WireReader(buf, end: len)
        i = r.i32()
        guard r.bool() else { return nil }
        return r.i32()
    }
}

struct P3HeightfieldPatch {
    let samples: P3HeightSamples
    let x: Range<Int>
    let z: Range<Int>
    let cell: V3
    var bounds = P3AABB(lower: .zero, upper: .zero)

    private func encodeCommon(_ w: inout P3WireWriter, range: SIMD2<Float>?) {
        w.u8(P3WireOp.statelessHeightfieldPatchOp)
        w.u32(UInt32(samples.heights.count))
        for h in samples.heights { w.f32(h) }
        w.u32(UInt32(max(0, samples.columns)))
        w.u32(UInt32(max(0, samples.rows)))
        w.f32(samples.step)
        w.u32(UInt32(x.lowerBound))
        w.u32(UInt32(x.upperBound))
        w.u32(UInt32(z.lowerBound))
        w.u32(UInt32(z.upperBound))
        w.v3(cell)
        if let rg = range {
            w.bool(true)
            w.f32(rg.x)
            w.f32(rg.y)
        } else {
            w.bool(false)
        }
    }

    mutating func refit(_ range: SIMD2<Float>? = nil) {
        var w = P3WireWriter(capacity: 64 + samples.heights.count * 4)
        encodeCommon(&w, range: range)
        w.bool(false)
        let (buf, len) = P3FFI.statelessExec(w.bytes, initialCapacity: 64)
        guard len >= 24 else { return }
        var r = P3WireReader(buf, end: len)
        bounds = r.aabb()
    }

    func visit(_ box: P3AABB, translation: V3 = .zero, _ triangle: (V3, V3, V3, UInt32) -> Void) {
        var w = P3WireWriter(capacity: 100 + samples.heights.count * 4)
        encodeCommon(&w, range: nil)
        w.bool(true)
        w.aabb(box)
        w.v3(translation)
        let (buf, len) = P3FFI.statelessExec(w.bytes, initialCapacity: 4096)
        guard len >= 28 else { return }
        var r = P3WireReader(buf, end: len)
        _ = r.aabb()
        let n = Int(r.u32())
        for _ in 0..<n {
            let a = r.v3()
            let b = r.v3()
            let c = r.v3()
            let key = r.u32()
            triangle(a, b, c, key)
        }
    }
}

extension P3World {
    func inspect() -> P3WorldInspection {
        if let cached = inspectCache { return cached }
        let len = execScratch { w in
            w.u8(P3WireOp.inspectWorld)
        }
        var r = P3WireReader(scratchOut, start: 4, end: len)

        let simCount = Int(r.u32())
        var sims: [P3BodySim] = []
        sims.reserveCapacity(simCount)
        for _ in 0..<simCount {
            sims.append(P3BodySim(
                c: r.v3(),
                q: r.quat(),
                c0: r.v3(),
                localCenter: r.v3(),
                invInertiaLocal: r.m3(),
                mass: r.f32(),
                invMass: r.f32(),
                sleepTime: r.f32(),
                minExtent: r.f32(),
                maxExtent: r.f32(),
                type: P3BodyType(rawValue: r.u8()) ?? .static,
                firstShape: r.i32()
            ))
        }

        let stateCount = Int(r.u32())
        var states: [P3BodyState] = []
        states.reserveCapacity(stateCount)
        for _ in 0..<stateCount {
            states.append(P3BodyState(v4: r.f4(), w4: r.f4()))
        }

        let shapeCount = Int(r.u32())
        var shapes: [P3ShapeData] = []
        shapes.reserveCapacity(shapeCount)
        for _ in 0..<shapeCount {
            shapes.append(P3ShapeData(
                next: r.i32(),
                kind: P3ShapeKind(rawValue: r.u8()) ?? .sphere,
                flags: r.u8(),
                poly: r.i32(),
                density: r.f32(),
                fat: r.aabb(),
                worldTransform: r.transform(),
                tight: r.aabb()
            ))
        }

        let polyCount = Int(r.u32())
        var polys: [P3PolyData] = []
        polys.reserveCapacity(polyCount)
        for i in 0..<polyCount {
            polys.append(P3PolyData(
                vStart: r.i32(),
                vCount: r.i32(),
                planeStart: r.i32(),
                fCount: r.i32(),
                faceStart: r.i32(),
                eStart: r.i32(),
                eCount: r.i32(),
                flat: r.bool(),
                isBox: r.bool(),
                centerAndRadius: r.f4(),
                polyIndex: Int32(i)
            ))
        }

        let vertCount = Int(r.u32())
        var polyVerts: [V3] = []
        polyVerts.reserveCapacity(vertCount)
        for _ in 0..<vertCount { polyVerts.append(r.v3()) }

        let planeCount = Int(r.u32())
        var polyPlanes: [SIMD4<Float>] = []
        polyPlanes.reserveCapacity(planeCount)
        for _ in 0..<planeCount { polyPlanes.append(r.f4()) }

        let contactCount = Int(r.u32())
        var contacts: [P3Contact] = []
        contacts.reserveCapacity(contactCount)
        for _ in 0..<contactCount {
            let sA = r.i32()
            let sB = r.i32()
            let bA = r.i32()
            let bB = r.i32()
            let fl = r.u8()
            let mc = r.i32()
            var pts: [P3ManifoldPoint] = []
            pts.reserveCapacity(Int(mc))
            for _ in 0..<Int(mc) {
                pts.append(P3ManifoldPoint(anchorB: r.v3(), separation: r.f32(), normalImpulse: r.f32(), id: r.u32()))
            }
            contacts.append(P3Contact(shapeA: sA, shapeB: sB, bodyA: bA, bodyB: bB, flags: fl, manifold: P3Manifold(points: pts, count: mc)))
        }

        let jointCount = Int(r.u32())
        var joints: [P3Joint] = []
        joints.reserveCapacity(jointCount)
        for _ in 0..<jointCount {
            joints.append(P3Joint(alive: r.bool(), bodyA: r.i32(), bodyB: r.i32(), motorEnabled: r.bool()))
        }

        let bundleCount = Int(r.u32())
        var jointBundles: [P3JointBundle] = []
        jointBundles.reserveCapacity(bundleCount)
        for _ in 0..<bundleCount {
            let j0 = r.i32(), j1 = r.i32(), j2 = r.i32(), j3 = r.i32()
            jointBundles.append(P3JointBundle(joint: SIMD4(j0, j1, j2, j3), lanes: r.i32()))
        }

        func readI32s() -> [Int32] {
            let n = Int(r.u32())
            var arr: [Int32] = []
            arr.reserveCapacity(n)
            for _ in 0..<n { arr.append(r.i32()) }
            return arr
        }

        let awake = readI32s()
        let fast = readI32s()
        let moveBuffer = readI32s()
        let solvedContacts = readI32s()
        let listsContacts = r.bool()
        let islandParents = readI32s()

        let hfCount = Int(r.u32())
        var heightfields: [P3HeightfieldBounds?] = []
        heightfields.reserveCapacity(hfCount)
        for _ in 0..<hfCount {
            if r.bool() {
                heightfields.append(P3HeightfieldBounds(bounds: r.aabb()))
            } else {
                heightfields.append(nil)
            }
        }

        let result = P3WorldInspection(
            sims: sims,
            states: states,
            shapes: shapes,
            polys: polys,
            polyVerts: polyVerts,
            polyPlanes: polyPlanes,
            contacts: contacts,
            joints: joints,
            jointBundles: jointBundles,
            awake: awake,
            fast: fast,
            moveBuffer: moveBuffer,
            solvedContacts: solvedContacts,
            listsContacts: listsContacts,
            islandParents: islandParents,
            heightfields: heightfields
        )
        inspectCache = result
        return result
    }

    var sims: P3Indexable<P3BodySim> { P3Indexable(items: inspect().sims) }
    var states: P3Indexable<P3BodyState> { P3Indexable(items: inspect().states) }
    var shapes: P3Indexable<P3ShapeData> { P3Indexable(items: inspect().shapes) }
    var polys: P3Indexable<P3PolyData> { P3Indexable(items: inspect().polys) }
    var polyVerts: [V3] { inspect().polyVerts }
    var polyPlanes: [SIMD4<Float>] { inspect().polyPlanes }
    var contacts: P3Indexable<P3Contact> { P3Indexable(items: inspect().contacts) }
    var joints: P3Indexable<P3Joint> { P3Indexable(items: inspect().joints) }
    var jointBundles: P3Indexable<P3JointBundle> { P3Indexable(items: inspect().jointBundles) }
    var awake: P3Indexable<Int32> { P3Indexable(items: inspect().awake) }
    var fast: P3Indexable<Int32> { P3Indexable(items: inspect().fast) }
    var moveBuffer: P3Indexable<Int32> { P3Indexable(items: inspect().moveBuffer) }
    var solvedContacts: P3Indexable<Int32> { P3Indexable(items: inspect().solvedContacts) }
    var heightfields: [P3HeightfieldBounds?] { inspect().heightfields }
    var contactEnds: P3ContactEnds { P3ContactEnds(world: self) }
    var islandParent: P3Islands { P3Islands(world: self) }
    var geometryRows: P3GeometryRows { P3GeometryRows(world: self) }

    func addPoly(_ b: P3HullBuild, isBox: Bool = false) -> Int32 {
        invalidateInspect()
        snapDirty = true
        let len = execScratch { w in
            w.u8(P3WireOp.addPoly)
            w.hullBuild(b)
            w.bool(isBox)
        }
        guard len >= 8 else { return -1 }
        var r = P3WireReader(scratchOut, start: 4, end: len)
        return r.i32()
    }

    func addTriangle(_ body: Int32, _ a: V3, _ b: V3, _ c: V3, _ d: P3ShapeDef) -> Int32 {
        invalidateInspect()
        snapDirty = true
        let len = execScratch { w in
            w.u8(P3WireOp.addTriangle)
            w.i32(body)
            w.v3(a)
            w.v3(b)
            w.v3(c)
            w.shapeDef(d)
        }
        guard len >= 8 else { return -1 }
        var r = P3WireReader(scratchOut, start: 4, end: len)
        return r.i32()
    }

    func shapeMass(_ s: Int32) -> P3MassData {
        let len = execScratch { w in
            w.u8(P3WireOp.shapeMass)
            w.i32(s)
        }
        guard len >= 56 else { return P3MassData(mass: 0, center: .zero, inertia: M3(0)) }
        var r = P3WireReader(scratchOut, start: 4, end: len)
        return r.massData()
    }

    func shapeAABB(_ s: Int32, _ bodyXf: P3Transform) -> P3AABB {
        let len = execScratch { w in
            w.u8(P3WireOp.shapeAabb)
            w.i32(s)
            w.transform(bodyXf)
        }
        guard len >= 28 else { return P3AABB(lower: .zero, upper: .zero) }
        var r = P3WireReader(scratchOut, start: 4, end: len)
        return r.aabb()
    }

    func listedContacts(of body: Int32) -> [Int32]? {
        let len = execScratch { w in
            w.u8(P3WireOp.listedContacts)
            w.i32(body)
        }
        guard len >= 5 else { return nil }
        var r = P3WireReader(scratchOut, start: 4, end: len)
        guard r.bool() else { return nil }
        let n = Int(r.u32())
        var out: [Int32] = []
        out.reserveCapacity(n)
        for _ in 0..<n { out.append(r.i32()) }
        return out
    }

    func sleepIslands(_ dt: Float) {
        queueVoid { w in
            w.u8(P3WireOp.sleepIslands)
            w.f32(dt)
        }
    }
}
