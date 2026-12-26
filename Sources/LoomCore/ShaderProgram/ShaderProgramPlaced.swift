import Foundation

private protocol PlacedSpriteTarget {
    mutating func blend(_ source: SIMD4<Float>, at index: Int, x: Int, y: Int)
}

extension Array: PlacedSpriteTarget where Element == SIMD4<Float> {
    @inline(__always) fileprivate mutating func blend(_ source: SIMD4<Float>, at index: Int, x: Int, y: Int) {
        self[index] = source + self[index] * (1 - source.w)
    }
}

public final class LoomPlacedSpriteLayer {
    private static let side = 32
    private static let maxSide = 16_384

    private final class Tile {
        let width: Int
        let height: Int
        var colors: [SIMD4<Float>]

        init(width: Int, height: Int) {
            self.width = width
            self.height = height
            colors = Array(repeating: .zero, count: width * height)
        }
    }

    fileprivate let width: Int
    fileprivate let height: Int
    private let columns: Int
    private let tileCount: Int
    private var tiles: [Tile?] = []
    private var touched: [Int] = []
    private var lastIndex = -1
    private var lastTile: Tile?
    private(set) var allocatedPixels = 0

    public init?(width: Int, height: Int) {
        guard (1...Self.maxSide).contains(width), (1...Self.maxSide).contains(height) else { return nil }
        self.width = width
        self.height = height
        columns = (width - 1) / Self.side + 1
        tileCount = columns * ((height - 1) / Self.side + 1)
    }

    public func forEachPixel(_ body: (Int, SIMD4<Float>) -> Void) {
        for index in touched {
            guard let tile = tiles[index] else { continue }
            let left = index % columns * Self.side, top = index / columns * Self.side
            let values = tile.colors
            for y in 0 ..< tile.height {
                let row = (top + y) * width + left, start = y * tile.width
                for x in 0 ..< tile.width {
                    let v = values[start + x]
                    if v.w > 0 || v.x > 0 || v.y > 0 || v.z > 0 { body(row + x, v) }
                }
            }
        }
    }
}

extension LoomPlacedSpriteLayer: PlacedSpriteTarget {
    @inline(__always) fileprivate func blend(_ source: SIMD4<Float>, at index: Int, x: Int, y: Int) {
        if tiles.isEmpty {
            guard source != .zero else { return }
            tiles = Array(repeating: nil, count: tileCount)
        }
        let column = x / Self.side, row = y / Self.side, key = row * columns + column
        if key != lastIndex {
            lastIndex = key
            lastTile = tiles[key]
        }
        if lastTile == nil {
            guard source != .zero else { return }
            let tile = Tile(width: min(Self.side, width - column * Self.side), height: min(Self.side, height - row * Self.side))
            tiles[key] = tile
            lastTile = tile
            touched.append(key)
            allocatedPixels += tile.width * tile.height
        }
        guard let tile = lastTile else { return }
        let at = (y % Self.side) * tile.width + x % Self.side
        tile.colors[at] = source + tile.colors[at] * (1 - source.w)
    }
}

package struct LoomShaderQuad {
    package let center: SIMD2<Float>
    package let size: SIMD2<Float>
    package let angle: Float
    package let opacity: Float
    package let index: Int
    package let cell: Float
    package var cellRect = SIMD4<Float>(0, 0, 1, 1)
    package var cellBox = SIMD4<Float>.zero
    package let args: SIMD4<Float>

    package func box(width: Int, height: Int, scale: SIMD2<Float>) -> (x: Range<Int>, y: Range<Int>)? {
        guard size.x != 0, size.y != 0, size.x.isFinite, size.y.isFinite, angle.isFinite else { return nil }
        let c = cos(angle), s = sin(angle)
        let dx = 0.5 * (abs(size.x * c) + abs(size.y * s)), dy = 0.5 * (abs(size.x * s) + abs(size.y * c))
        func edge(_ x: Float, _ limit: Int, _ rule: FloatingPointRoundingRule) -> Int {
            Int(min(Float(limit), max(0, x.rounded(rule))))
        }
        let x0 = edge((center.x - dx) * scale.x, width, .down), x1 = edge((center.x + dx) * scale.x, width, .up)
        let y0 = edge((center.y - dy) * scale.y, height, .down), y1 = edge((center.y + dy) * scale.y, height, .up)
        return x0 < x1 && y0 < y1 ? (x0 ..< x1, y0 ..< y1) : nil
    }

    @inlinable @inline(__always)
    package func raster(width: Int, height: Int, scale: SIMD2<Float>,
                       _ body: (_ x: Int, _ y: Int, _ inside: SIMDMask<SIMD4<Int32>>, _ px: SIMD4<Float>, _ py: Float, _ u: SIMD4<Float>, _ v: SIMD4<Float>) -> Void) {
        guard let area = box(width: width, height: height, scale: scale) else { return }
        let c = cos(angle), s = sin(angle)
        for y in area.y {
            let py = (Float(y) + 0.5) / scale.y, dy = py - center.y
            for x in stride(from: area.x.lowerBound, to: area.x.upperBound, by: 4) {
                let columns = SIMD4<Int32>(0, 1, 2, 3) &+ Int32(x), px = (SIMD4<Float>(columns) + 0.5) / scale.x, dx = px - center.x
                let u = (dx * c + dy * s) / size.x + 0.5, v = (dy * c - dx * s) / size.y + 0.5
                let inside = (u .>= 0) .& (u .< 1) .& (v .>= 0) .& (v .< 1) .& (columns .< Int32(area.x.upperBound))
                if any(inside) { body(x, y, inside, px, py, u, v) }
            }
        }
    }
}

extension LoomShaderQuad {
    package init?(_ packed: [Float], at index: Int) {
        let start = index * LoomShaderInstanceSpec.floatsPerInstance
        let v = Array(packed[start ..< start + LoomShaderInstanceSpec.floatsPerInstance])
        guard v.allSatisfy(\.isFinite) else { return nil }
        self.init(center: SIMD2(v[0], v[1]), size: SIMD2(v[2], v[3]) * v[4], angle: v[5], opacity: v[6], index: index, cell: v[7],
                  cellRect: SIMD4(v[8], v[9], v[10], v[11]), cellBox: SIMD4(v[16], v[17], v[18], v[19]), args: SIMD4(v[12], v[13], v[14], v[15]))
    }

    fileprivate init?(from placer: LoomShaderMachine, at index: Int) {
        placer.set(.instanceIndex, SIMD4(Float(index), 0, 0, 0))
        let p = placer.place()
        guard p.count == 16, p.allSatisfy(\.isFinite), p[12] > 0, p[2] > 0 else { return nil }
        self.init(center: SIMD2(p[0], p[1]), size: SIMD2(repeating: p[2]), angle: p[3], opacity: min(p[12], 1), index: index, cell: p[13],
                  cellBox: SIMD4(p[8], p[9], p[10], p[11]), args: SIMD4(p[4], p[5], p[6], p[7]))
    }
}

extension LoomShaderMachine {
    package func begin(width: Int, height: Int, size: SIMD2<Float>, time: Float, arguments: [SIMD4<Float>]) {
        set(.size, SIMD4(size.x, size.y, 0, 0))
        set(.targetSize, SIMD4(Float(width), Float(height), 0, 0))
        set(.scale, SIMD4(Float(width) / size.x, 0, 0, 0))
        set(.time, SIMD4(time, 0, 0, 0))
        for (i, v) in arguments.enumerated() { setArgument(i, v) }
        set(.instanceOpacity, SIMD4(1, 0, 0, 0))
        set(.instanceCellRect, SIMD4(0, 0, 1, 1))
    }

    package func set(_ quad: LoomShaderQuad) {
        set(.instanceOpacity, SIMD4(quad.opacity, 0, 0, 0))
        set(.instanceCell, SIMD4(quad.cell, 0, 0, 0))
        set(.instanceIndex, SIMD4(Float(quad.index), 0, 0, 0))
        set(.instanceArgs, quad.args)
        set(.instanceCellRect, quad.cellRect)
        set(.instanceCellBox, quad.cellBox)
    }
}

package struct LoomPlacedSpriteCoverage {
    private var remainingPixels: Int
    private var remainingInstances = 512
    private let width: Int
    private let height: Int
    private let size: SIMD2<Float>
    private let scale: SIMD2<Float>

    package init?(width: Int, height: Int, size: SIMD2<Float>) {
        guard (1...16_384).contains(width), (1...16_384).contains(height), size.x > 0, size.y > 0,
              size.x.isFinite, size.y.isFinite else { return nil }
        self.width = width
        self.height = height
        self.size = size
        scale = SIMD2(Float(width) / size.x, Float(height) / size.y)
        guard scale.x.isFinite, scale.y.isFinite else { return nil }
        remainingPixels = max(1, width * height / 8)
    }

    package mutating func add(placer: LoomShaderMachine, count: Int, time: Float, arguments: [SIMD4<Float>]) -> Bool {
        guard count >= 0, count <= remainingInstances, placer.kind == .place, arguments.count == 8 else { return false }
        remainingInstances -= count
        let saved = placer.lanes
        defer { placer.lanes = saved }
        placer.begin(width: width, height: height, size: size, time: time, arguments: arguments)
        for index in 0 ..< count {
            guard let box = LoomShaderQuad(from: placer, at: index)?.box(width: width, height: height, scale: scale) else { continue }
            let area = box.x.count * box.y.count
            guard area <= remainingPixels else { return false }
            remainingPixels -= area
        }
        return true
    }
}

public enum LoomPlacedSprites {
    public static func draw(fragment: LoomShaderMachine, placer: LoomShaderMachine, count: Int, size: SIMD2<Float>, width: Int, height: Int,
                            time: Float, arguments: [SIMD4<Float>], into color: inout [SIMD4<Float>]) {
        guard size.x > 0, size.y > 0, width > 0, height > 0, color.count == width * height else { return }
        drawPlaced(fragment: fragment, placer: placer, count: count, size: size, width: width, height: height, time: time, arguments: arguments, into: &color)
    }

    public static func draw(fragment: LoomShaderMachine, placer: LoomShaderMachine, count: Int, size: SIMD2<Float>, width: Int, height: Int,
                            time: Float, arguments: [SIMD4<Float>], into layer: LoomPlacedSpriteLayer) {
        guard size.x > 0, size.y > 0, width == layer.width, height == layer.height else { return }
        var target = layer
        drawPlaced(fragment: fragment, placer: placer, count: count, size: size, width: width, height: height, time: time, arguments: arguments, into: &target)
    }

    @inline(__always) private static func drawPlaced<T: PlacedSpriteTarget>(fragment: LoomShaderMachine, placer: LoomShaderMachine, count: Int, size: SIMD2<Float>, width: Int, height: Int,
                                                           time: Float, arguments: [SIMD4<Float>], into color: inout T) {
        let scale = SIMD2(Float(width) / size.x, Float(height) / size.y)
        func light(_ v: Float) -> Float { min(max(v, 0), 65_504) }
        for machine in [fragment, placer] { machine.begin(width: width, height: height, size: size, time: time, arguments: arguments) }
        for index in 0 ..< count {
            guard let quad = LoomShaderQuad(from: placer, at: index) else { continue }
            fragment.set(quad)
            quad.raster(width: width, height: height, scale: scale) { x, y, inside, px, py, u, v in
                fragment.set(.position, lanes: px, SIMD4(repeating: py))
                fragment.set(.instanceUV, lanes: u, v)
                fragment.set(.instanceCellUV, lanes: u, v)
                let made = fragment.run(inside)
                for i in 0 ..< 4 where inside[i] {
                    let v = SIMD4(made.x[i], made.y[i], made.z[i], made.w[i])
                    guard v.x.isFinite, v.y.isFinite, v.z.isFinite, v.w.isFinite else { continue }
                    color.blend(SIMD4(light(v.x), light(v.y), light(v.z), min(max(v.w, 0), 1)), at: y * width + x + i, x: x + i, y: y)
                }
            }
        }
    }
}
