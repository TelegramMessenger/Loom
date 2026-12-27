import CLoomBridge
import LoomBridge
import LoomModelPayload
import LoomSIMD

struct RasterLocal3D {
    let point: F3
    let normal: F3

    func mixed(_ other: RasterLocal3D, _ t: Float) -> RasterLocal3D {
        RasterLocal3D(point: point + (other.point - point) * t, normal: normal + (other.normal - normal) * t)
    }
}

struct RasterVertex3D {
    static let left: UInt8 = 1, right: UInt8 = 2, below: UInt8 = 4, above: UInt8 = 8, near: UInt8 = 16, far: UInt8 = 32
    static let outside: UInt8 = 63, wide: UInt8 = 64, invalid: UInt8 = 128
    static let guardBand: Float = 8
    static let subpixels: Float = 256

    var clip: F4
    var world: F3
    var normal: F3
    var color: F4
    var uv = SIMD2<Float>(0, 0)
    var screen = SIMD4<Float>(0, 0, 0, 0)
    var code: UInt8 = 0
    var glyph = -1

    @inline(__always)
    init(clip: F4, world: F3, normal: F3, color: F4, uv: SIMD2<Float> = .zero, half: SIMD2<Float>) {
        (self.clip, self.world, self.normal, self.color, self.uv) = (clip, world, normal, color, uv)
        let w = clip.w
        guard (clip * 0 + F4(world * 0, 0) + F4(normal * 0, 0)).sum() == 0 else {
            code = Self.invalid
            return
        }
        if abs(clip.x) <= w, abs(clip.y) <= w, clip.z >= 0, clip.z <= w {
            project(half)
            return
        }
        if clip.x < -w { code |= Self.left }
        if clip.x > w { code |= Self.right }
        if clip.y < -w { code |= Self.below }
        if clip.y > w { code |= Self.above }
        if clip.z < 0 { code |= Self.near }
        if clip.z > w { code |= Self.far }
        let reach = w * Self.guardBand
        if abs(clip.x) > reach || abs(clip.y) > reach { code |= Self.wide }
        if code & (Self.near | Self.wide) == 0 { project(half) }
    }

    @inline(__always)
    mutating func project(_ half: SIMD2<Float>) {
        guard clip.w > 0 else {
            code = Self.invalid
            return
        }
        let inverse = 1 / clip.w
        screen = SIMD4(Self.nearest((clip.x * inverse + 1) * half.x * Self.subpixels) / Self.subpixels,
                       Self.nearest((1 - clip.y * inverse) * half.y * Self.subpixels) / Self.subpixels, clip.z * inverse, inverse)
    }

    @inline(__always)
    static func nearest(_ value: Float) -> Float {
        guard abs(value) < 0x1p23 else { return value.rounded() }
        let whole = Float(Int32(value)), rest = value - whole
        return rest >= 0.5 ? whole + 1 : rest <= -0.5 ? whole - 1 : whole
    }

    func mixed(_ other: RasterVertex3D, _ share: Float) -> RasterVertex3D {
        var made = self
        made.clip += (other.clip - clip) * share
        made.world += (other.world - world) * share
        made.normal += (other.normal - normal) * share
        made.color += (other.color - color) * share
        made.uv += (other.uv - uv) * share
        made.code = 0
        return made
    }
}

struct RasterEdge3D {
    enum Side: UInt8 { case left, right, open, closed }

    var side = Side.open
    var start = 0.0
    var slope = 0.0

    @inline(__always)
    init(_ a: SIMD2<Double>, _ b: SIMD2<Double>) {
        let across = a.y - b.y, down = b.x - a.x, offset = b.y * a.x - b.x * a.y
        if across == 0 {
            side = down > 0 ? .closed : .open
            (start, slope) = (offset, down)
        } else {
            side = across > 0 ? .left : .right
            let line = SIMD2(-offset, -down) / across
            (start, slope) = (line.x, line.y)
        }
    }

    @inline(__always)
    static func whole(_ value: Double) -> Int {
        let whole = Int(value)
        return Double(whole) < value ? whole + 1 : whole
    }
}

struct RasterTriangle3D {
    var a: Int32, b: Int32, c: Int32
    var surface: Int32
    var turned: Bool
    var isEven: Bool
    var even: F4
    var minX: Int32, maxX: Int32, minY: Int32, maxY: Int32
    var edges: (RasterEdge3D, RasterEdge3D, RasterEdge3D)
    var depth: SIMD3<Float>
    var weight: F3, weightX: F3, weightY: F3
}

struct RasterMaterialFrame3D {
    var width = 0
    var height = 0
    var vertices: [RasterVertex3D] = []
    var triangles: [RasterTriangle3D] = []
    var triangleIDs: [UInt32] = []
    var sourceCount: UInt32 = 0
    var surfaces: [RasterSurface3D] = []
    var materials: [RasterMaterial3D] = []
    var locals: [RasterLocal3D] = []
    var shading: RasterMaterialLane3D?

    var bands: [[UInt32]] = []
    var half = SIMD2<Float>(0, 0)
    var time = 0.0
    var polygon: [RasterVertex3D] = []
    var clipped: [RasterVertex3D] = []
}

final class RasterShaderBand3D {
    static let bandHeight = 16
    private static let wholeFloats: Float = 0x1p23
    private var owner: [SIMD4<UInt32>] = []
    private var colors: [SIMD4<UInt32>] = []
    private(set) var pixels: [UInt8] = []
    private(set) var done = false
    var bytes: Int { (owner.capacity + colors.capacity) * 16 + pixels.capacity }

    func draw(_ frame: RasterMaterialFrame3D, _ prepared: LoomBridgeObject, _ lane: Int, _ band: Int, _ painted: Bool) {
        done = false
        let block = frame.width * Self.bandHeight
        if pixels.count != block * 4 { pixels = Array(repeating: 0, count: block * 4) }
        let top = band * Self.bandHeight, count = frame.width * min(Self.bandHeight, frame.height - top)
        if painted {
            done = loom_raster_resolve(prepared.id, lane, band, colors, 0, &pixels, count * 4) == LOOM_BRIDGE_DONE
            return
        }
        if owner.count != block {
            owner = Array(repeating: .zero, count: block)
            colors = owner
        }
        guard loom_raster_owners(prepared.id, lane, band, &owner, count * 4) == LOOM_BRIDGE_DONE else { return }
        Self.paint(frame, top, count, owner, &colors)
        done = loom_raster_resolve(prepared.id, lane, band, colors, count * 4, &pixels, count * 4) == LOOM_BRIDGE_DONE
    }

    private static func paint(_ frame: RasterMaterialFrame3D, _ top: Int, _ count: Int, _ owner: [SIMD4<UInt32>], _ colors: inout [SIMD4<UInt32>]) {
        frame.shading?.hold(owner, top: top)
        var brushes = Array(repeating: Brush(), count: 8)
        for row in 0..<(count / frame.width) {
            let start = row * frame.width, y = top + row
            for x in 0..<frame.width {
                let i = start + x, ids = owner[i]
                guard ids != .zero else { continue }
                if ids == SIMD4(repeating: ids.x) {
                    let value = brushes[Int(ids.x & 7)].color(frame, ids.x, x: x, y: y, owner, start)
                    colors[i] = SIMD4(repeating: value)
                    continue
                }
                var sample = SIMD4<UInt32>.zero
                for j in 0..<4 where ids[j] > 0 {
                    let id = ids[j]
                    if j > 0 && ids[j - 1] == id { sample[j] = sample[j - 1] }
                    else { sample[j] = brushes[Int(id & 7)].color(frame, id, x: x, y: y, owner, start) }
                }
                colors[i] = sample
            }
        }
        frame.shading?.hold([], top: 0)
    }

    static func constant(_ t: RasterTriangle3D) -> UInt32 {
        Brush.bytes(RasterQuad3D(t.even)).x
    }

    private struct Brush {
        private var id = UInt32.max
        private var from = 0
        private var reach: UInt = 0
        private var clashes = false
        private(set) var colors = SIMD4<UInt32>(repeating: 0)

        @inline(__always)
        mutating func color(_ frame: RasterMaterialFrame3D, _ next: UInt32, x: Int, y: Int, _ owner: [SIMD4<UInt32>], _ row: Int) -> UInt32 {
            let place = y &* (2 * SceneRaster3D.maxSide) &+ x
            if next != id || UInt(bitPattern: place &- from) >= reach {
                (id, from) = (next, place)
                var seen = SIMDMask<SIMD4<Int32>>(repeating: true)
                for i in 1..<4 { seen[i] = x + i < frame.width && any(owner[row + x + i] .== next) }
                if frame.shading != nil {
                    clashes = false
                    for ids in owner[row + x..<row + min(x + 4, frame.width)] where any((ids .!= next) .& ((ids & 7) .== (next & 7))) { clashes = true }
                }
                load(frame, next, x: x, y: y, seen)
            }
            return colors[(place &- from) & 3]
        }

        @inline(never)
        mutating func load(_ frame: RasterMaterialFrame3D, _ id: UInt32, x: Int, y: Int, _ seen: SIMDMask<SIMD4<Int32>>) {
            reach = .max
            let t = frame.triangles[Int(id) - 1]
            guard !t.isEven else { return colors = Self.bytes(RasterQuad3D(t.even)) }
            reach = 4
            colors = shaded(frame, t, id, x: x, y: y, seen)
        }

        @inline(__always)
        static func bytes(_ color: RasterQuad3D) -> SIMD4<UInt32> {
            @inline(__always)
            func byte(_ part: F4) -> SIMD4<UInt32> {
                let level = F4.zero.replacing(with: part.replacing(with: 1, where: part .> 1), where: part .> 0) * 255 + 0.5
                let near = level + wholeFloats, whole = near.replacing(with: near - 1, where: near - wholeFloats .> level)
                return SIMD4(whole.x.bitPattern, whole.y.bitPattern, whole.z.bitPattern, whole.w.bitPattern) & 255
            }
            return byte(color.x) | byte(color.y) &<< 8 | byte(color.z) &<< 16 | 0xFF00_0000
        }

        @inline(__always)
        private mutating func shaded(_ frame: RasterMaterialFrame3D, _ t: RasterTriangle3D, _ id: UInt32, x: Int, y: Int, _ seen: SIMDMask<SIMD4<Int32>>) -> SIMD4<UInt32> {
            let across = SIMD4<Float>(0, 1, 2, 3) + Float(x - Int(t.minX)), down = Float(y - Int(t.minY))
            var shares = RasterQuad3D(t.weight, t.weightX, t.weightY, shares: RasterQuad3D(F4(repeating: 1), across, F4(repeating: down)))
            let sum = shares.x + shares.y + shares.z
            shares = shares / sum
            for i in 0..<4 where !(sum[i] > 0) { (shares.x[i], shares.y[i], shares.z[i]) = (1 / 3, 1 / 3, 1 / 3) }
            let surface = frame.surfaces[Int(t.surface)]
            if surface.shader >= 0, let shading = frame.shading { return Self.bytes(shading.colors(frame, id &- 1, surface.shader, shares, x: x, y: y, seen, clashes: clashes)) }
            let a = frame.vertices[Int(t.a)], b = frame.vertices[Int(t.b)], c = frame.vertices[Int(t.c)]
            let base = RasterQuad3D(shares.mixed(a.color.x, b.color.x, c.color.x), shares.mixed(a.color.y, b.color.y, c.color.y),
                                    shares.mixed(a.color.z, b.color.z, c.color.z))
            return Self.bytes(base)
        }
    }
}
