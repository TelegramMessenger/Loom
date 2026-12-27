import CLoomBridge
import Foundation
import LoomBridge

public final class LoomPlacedSpriteLayer {
    fileprivate let width: Int
    fileprivate let height: Int
    fileprivate let object: LoomBridgeObject
    var allocatedPixels: Int { loom_shader_allocated(object.id) }

    public init?(width: Int, height: Int) {
        guard let layer = try? LoomBridgeObject(loom_shader_layer(width, height)) else { return nil }
        self.width = width
        self.height = height
        object = layer
    }

    private final class Visitor {
        let width: Int
        let body: (Int, SIMD4<Float>) -> Void
        init(_ width: Int, _ body: @escaping (Int, SIMD4<Float>) -> Void) {
            self.width = width
            self.body = body
        }
    }

    public func forEachPixel(_ body: (Int, SIMD4<Float>) -> Void) {
        withoutActuallyEscaping(body) { visit in
            let visitor = Visitor(width, visit)
            withExtendedLifetime(visitor) {
                _ = loom_shader_tiles(object.id, { context, start, columns, data, count in
                    let v = Unmanaged<Visitor>.fromOpaque(context).takeUnretainedValue()
                    for i in 0..<count {
                        let p = i * 4
                        let color = SIMD4(data[p], data[p + 1], data[p + 2], data[p + 3])
                        if any(color .> 0) { v.body(start + i / columns * v.width + i % columns, color) }
                    }
                }, Unmanaged.passUnretained(visitor).toOpaque())
            }
        }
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
    private let coverage: LoomBridgeObject

    package init?(width: Int, height: Int, size: SIMD2<Float>) {
        guard let object = try? LoomBridgeObject(loom_shader_coverage(width, height, size.x, size.y)) else { return nil }
        coverage = object
    }

    package mutating func add(placer: LoomShaderMachine, count: Int, time: Float, arguments: [SIMD4<Float>]) -> Bool {
        guard count >= 0, arguments.count == 8, placer.cost.isFinite else { return false }
        return withExtendedLifetime(placer) {
            arguments.withUnsafeBytes {
                loom_shader_add(coverage.id, placer.worker.id, count, time, $0.bindMemory(to: Float.self).baseAddress!, 32)
            }
        }
    }
}

public enum LoomPlacedSprites {
    @discardableResult
    public static func draw(fragment: LoomShaderMachine, placer: LoomShaderMachine, count: Int, size: SIMD2<Float>, width: Int, height: Int,
                            time: Float, arguments: [SIMD4<Float>], into color: inout [SIMD4<Float>]) -> Bool {
        guard (1...16_384).contains(width), (1...16_384).contains(height), color.count == width * height, color.count <= 16 << 20 else { return false }
        return color.withUnsafeMutableBytes {
            draw(fragment, placer, count, size, width, height, time, arguments, 0, $0.bindMemory(to: Float.self).baseAddress, $0.count / 4)
        }
    }

    @discardableResult
    public static func draw(fragment: LoomShaderMachine, placer: LoomShaderMachine, count: Int, size: SIMD2<Float>, width: Int, height: Int,
                            time: Float, arguments: [SIMD4<Float>], into layer: LoomPlacedSpriteLayer) -> Bool {
        guard width == layer.width, height == layer.height else { return false }
        return withExtendedLifetime(layer) { draw(fragment, placer, count, size, width, height, time, arguments, layer.object.id, nil, 0) }
    }

    private static func draw(_ fragment: LoomShaderMachine, _ placer: LoomShaderMachine, _ count: Int, _ size: SIMD2<Float>, _ width: Int,
                             _ height: Int, _ time: Float, _ arguments: [SIMD4<Float>], _ layer: UInt64, _ pixels: UnsafeMutablePointer<Float>?, _ length: Int) -> Bool {
        guard count > 0, count <= LoomShaderCode.maxAppInstances, fragment.cost.isFinite, placer.cost.isFinite else { return false }
        return withExtendedLifetime((fragment, placer)) {
            arguments.withUnsafeBytes { data in
                var empty: Float = 0
                return withUnsafePointer(to: &empty) { spare in
                    loom_shader_sprites(fragment.worker.id, placer.worker.id, count, width, height, size.x, size.y, time,
                                            data.bindMemory(to: Float.self).baseAddress ?? spare, min(arguments.count, 8) * 4,
                                            layer, pixels, length, fragment.callback, fragment.context) == LOOM_BRIDGE_DONE
                }
            }
        }
    }
}
