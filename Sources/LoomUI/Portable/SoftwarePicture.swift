import Foundation
import LoomCore
import LoomGeometry

struct LoomPixelGrid {
    let width: Int
    let height: Int
    let bytesPerRow: Int
    let pixels: [UInt8]

    init(width: Int, height: Int, bytesPerRow: Int, pixels: [UInt8]) {
        (self.width, self.height, self.bytesPerRow, self.pixels) = (width, height, bytesPerRow, pixels)
    }

    func pixel(_ x: Int, _ y: Int) -> SIMD4<Float> {
        let start = max(0, min(height - 1, y)) * bytesPerRow + max(0, min(width - 1, x)) * 4
        return SIMD4(Float(pixels[start]), Float(pixels[start + 1]), Float(pixels[start + 2]), Float(pixels[start + 3])) / 255
    }

    func smooth(_ x: CGFloat, _ y: CGFloat) -> SIMD4<Float> {
        let left = (x - 0.5).rounded(.down), top = (y - 0.5).rounded(.down)
        let fx = Float(x - 0.5 - left), fy = Float(y - 0.5 - top), column = Int(left), row = Int(top)
        if fx < 0.001, fy < 0.001 { return pixel(column, row) }
        let upper = pixel(column, row) * (1 - fx) + pixel(column + 1, row) * fx
        let lower = pixel(column, row + 1) * (1 - fx) + pixel(column + 1, row + 1) * fx
        return upper * (1 - fy) + lower * fy
    }
}

struct LoomPixelSampler {
    private static let sampleLimit = 16

    private let grid: LoomPixelGrid
    private let rect: CGRect
    private let nearest: Bool
    private let across: Int
    private let down: Int
    private let place: CGAffineTransform

    init?(_ grid: LoomPixelGrid, in rect: CGRect, quality: LoomPictureDrawing.Quality, place: CGAffineTransform) {
        guard rect.width > 0, rect.height > 0, grid.width > 0, grid.height > 0 else { return nil }
        (self.grid, self.rect, self.place, nearest) = (grid, rect, place, quality == .none)
        func samples(_ dx: CGFloat, _ dy: CGFloat) -> Int {
            let columns = dx / rect.width * CGFloat(grid.width), rows = dy / rect.height * CGFloat(grid.height)
            let step = (columns * columns + rows * rows).squareRoot()
            return step.isFinite ? max(1, min(Self.sampleLimit, Int((step - 0.01).rounded(.up)))) : 1
        }
        across = nearest ? 1 : samples(place.a, place.b)
        down = nearest ? 1 : samples(place.c, place.d)
    }

    func color(x: Int, y: Int) -> SIMD4<Float> {
        var sum = SIMD4<Float>.zero
        for row in 0 ..< down {
            for column in 0 ..< across {
                let device = CGPoint(x: CGFloat(x) + (CGFloat(column) + 0.5) / CGFloat(across), y: CGFloat(y) + (CGFloat(row) + 0.5) / CGFloat(down))
                let point = device.applying(place)
                let u = (point.x - rect.minX) / rect.width * CGFloat(grid.width), v = (rect.maxY - point.y) / rect.height * CGFloat(grid.height)
                guard abs(u) < 1e9, abs(v) < 1e9 else { continue }
                sum += nearest ? grid.pixel(Int(u.rounded(.down)), Int(v.rounded(.down))) : grid.smooth(u, v)
            }
        }
        return sum / Float(across * down)
    }
}

struct LoomShapeCoverage {
    enum Shape {
        case rect(CGRect)
        case ellipse(CGRect)

        var bounds: CGRect {
            switch self {
            case let .rect(rect), let .ellipse(rect): return rect
            }
        }

        func contains(_ point: CGPoint) -> Bool {
            switch self {
            case let .rect(rect):
                return point.x >= rect.minX && point.x < rect.maxX && point.y >= rect.minY && point.y < rect.maxY
            case let .ellipse(rect):
                let x = (point.x - rect.midX) / (rect.width / 2), y = (point.y - rect.midY) / (rect.height / 2)
                return x * x + y * y <= 1
            }
        }
    }

    private static let grid = 8

    private let shape: Shape
    private let place: CGAffineTransform
    private let frame: CGRect
    private let isUpright: Bool

    init?(_ shape: Shape, transform: CGAffineTransform) {
        let bounds = shape.bounds, determinant = transform.a * transform.d - transform.b * transform.c
        guard bounds.width > 0, bounds.height > 0, determinant != 0, determinant.isFinite else { return nil }
        self.shape = shape
        place = transform.inverted()
        frame = bounds.applying(transform)
        guard LoomRuntimeLimits.isSane(frame) else { return nil }
        if case .rect = shape { isUpright = (transform.b == 0 && transform.c == 0) || (transform.a == 0 && transform.d == 0) } else { isUpright = false }
    }

    func columns(in width: Int) -> Range<Int> { Self.span(frame.minX, frame.maxX, limit: width) }
    func rows(in height: Int) -> Range<Int> { Self.span(frame.minY, frame.maxY, limit: height) }

    private static func span(_ low: CGFloat, _ high: CGFloat, limit: Int) -> Range<Int> {
        let start = max(0, min(CGFloat(limit), low.rounded(.down))), end = max(start, min(CGFloat(limit), high.rounded(.up)))
        return Int(start) ..< Int(end)
    }

    func value(x: Int, y: Int) -> Float {
        let left = CGFloat(x), top = CGFloat(y)
        if isUpright {
            let width = min(left + 1, frame.maxX) - max(left, frame.minX), height = min(top + 1, frame.maxY) - max(top, frame.minY)
            return Float(max(0, width) * max(0, height))
        }
        func holds(_ dx: CGFloat, _ dy: CGFloat) -> Bool { shape.contains(CGPoint(x: left + dx, y: top + dy).applying(place)) }
        if holds(0, 0), holds(1, 0), holds(0, 1), holds(1, 1) { return 1 }
        var hits = 0
        let side = CGFloat(Self.grid)
        for row in 0 ..< Self.grid {
            for column in 0 ..< Self.grid where holds((CGFloat(column) + 0.5) / side, (CGFloat(row) + 0.5) / side) { hits += 1 }
        }
        return Float(hits) / Float(Self.grid * Self.grid)
    }
}

struct LoomLinearRamp {
    private let colors: [SIMD4<Float>]
    private let start: CGPoint
    private let axis: CGPoint
    private let place: CGAffineTransform

    init?(_ colors: [SIMD4<Float>], from start: CGPoint, to end: CGPoint, place: CGAffineTransform) {
        let dx = end.x - start.x, dy = end.y - start.y, length = dx * dx + dy * dy
        guard !colors.isEmpty, length > 0, length.isFinite else { return nil }
        (self.colors, self.start, self.place, axis) = (colors, start, place, CGPoint(x: dx / length, y: dy / length))
    }

    func color(x: Int, y: Int) -> SIMD4<Float> {
        let point = CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5).applying(place)
        let part = (point.x - start.x) * axis.x + (point.y - start.y) * axis.y
        let position = Float(max(0, min(1, part))) * Float(colors.count - 1), index = min(Int(position), colors.count - 1)
        let next = min(index + 1, colors.count - 1), fraction = position - Float(index)
        return LoomSoftwarePicture.premultiplied(colors[index] * (1 - fraction) + colors[next] * fraction)
    }
}

struct LoomSoftwarePicture {
    private enum Source {
        case color(SIMD4<Float>)
        case ramp(LoomLinearRamp)
        case picture(LoomPixelSampler)

        func color(x: Int, y: Int) -> SIMD4<Float> {
            switch self {
            case let .color(color): return color
            case let .ramp(ramp): return ramp.color(x: x, y: y)
            case let .picture(sampler): return sampler.color(x: x, y: y)
            }
        }
    }

    private struct Cut {
        let area: LoomShapeCoverage
        let sampler: LoomPixelSampler

        func value(x: Int, y: Int) -> Float { area.value(x: x, y: y) * sampler.color(x: x, y: y).w }
    }

    let width: Int
    let height: Int
    let bytesPerRow: Int
    private(set) var pixels: [UInt8]
    private let isOpaque: Bool

    init?(_ drawing: LoomPictureDrawing, grid: (LoomPixelImage) -> LoomPixelGrid?) {
        guard let (width, height) = LoomRuntimeLimits.bitmap(width: CGFloat(drawing.pixelWidth), height: CGFloat(drawing.pixelHeight), scale: 1) else { return nil }
        (self.width, self.height, bytesPerRow, isOpaque) = (width, height, LoomBitmapPlan.rowBytes(width), drawing.isOpaque)
        pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        if isOpaque { for index in stride(from: 3, to: pixels.count, by: 4) { pixels[index] = 255 } }
        let base = CGAffineTransform(a: drawing.scale, b: 0, c: 0, d: -drawing.scale, tx: 0, ty: CGFloat(height))
        var mask: LoomPictureDrawing.Mask?, cut: Cut?
        for step in drawing.steps {
            if step.mask != mask {
                mask = step.mask
                cut = mask.flatMap { Self.cut($0, base: base, grid: grid) }
            }
            if mask == nil || cut != nil { draw(step, transform: step.transform.concatenating(base), cut: cut, grid: grid) }
        }
    }

    static func premultiplied(_ color: SIMD4<Float>) -> SIMD4<Float> {
        SIMD4(color.x * color.w, color.y * color.w, color.z * color.w, color.w)
    }

    private static func parts(_ color: LoomColor?) -> SIMD4<Float> {
        guard let parts = color?.components, let first = parts.first, let alpha = parts.last, parts.count > 1 else { return SIMD4(0, 0, 0, 1) }
        return parts.count == 4 ? SIMD4(Float(parts[2]), Float(parts[1]), Float(first), Float(alpha)) : SIMD4(Float(first), Float(first), Float(first), Float(alpha))
    }

    private static func cut(_ mask: LoomPictureDrawing.Mask, base: CGAffineTransform, grid: (LoomPixelImage) -> LoomPixelGrid?) -> Cut? {
        let transform = mask.transform.concatenating(base)
        guard let area = LoomShapeCoverage(.rect(mask.rect), transform: transform), let grid = grid(mask.image),
              let sampler = LoomPixelSampler(grid, in: mask.rect, quality: mask.quality, place: transform.inverted()) else { return nil }
        return Cut(area: area, sampler: sampler)
    }

    private mutating func draw(_ step: LoomPictureDrawing.Step, transform: CGAffineTransform, cut: Cut?, grid: (LoomPixelImage) -> LoomPixelGrid?) {
        let shape: LoomShapeCoverage.Shape?, source: Source?
        switch step.content {
        case let .clear(rect):
            (shape, source) = (.rect(rect), nil)
        case let .fill(color, rect):
            (shape, source) = (.rect(rect), .color(Self.premultiplied(Self.parts(color))))
        case let .ellipse(color, rect):
            (shape, source) = (.ellipse(rect), .color(Self.premultiplied(Self.parts(color))))
        case let .image(image, rect, quality):
            guard transform.a * transform.d - transform.b * transform.c != 0, let grid = grid(image),
                  let sampler = LoomPixelSampler(grid, in: rect, quality: quality, place: transform.inverted()) else { return }
            (shape, source) = (.rect(rect), .picture(sampler))
        case let .gradient(colors, start, end):
            guard transform.a * transform.d - transform.b * transform.c != 0,
                  let ramp = LoomLinearRamp(colors.map(Self.parts), from: start, to: end, place: transform.inverted()) else { return }
            (shape, source) = (nil, .ramp(ramp))
        }
        let area = shape.flatMap { LoomShapeCoverage($0, transform: transform) }
        guard shape == nil || area != nil else { return }
        let columns = area?.columns(in: width) ?? 0 ..< width, opacity = Float(max(0, min(1, step.opacity)))
        for y in area?.rows(in: height) ?? 0 ..< height {
            for x in columns {
                let coverage = (area?.value(x: x, y: y) ?? 1) * (cut?.value(x: x, y: y) ?? 1)
                if coverage > 0 { blend(source.map { $0.color(x: x, y: y) * opacity }, step.blend, coverage: coverage, x: x, y: y) }
            }
        }
    }

    private mutating func blend(_ source: SIMD4<Float>?, _ mode: LoomPictureDrawing.Blend, coverage: Float, x: Int, y: Int) {
        let start = y * bytesPerRow + x * 4
        let under = SIMD4(Float(pixels[start]), Float(pixels[start + 1]), Float(pixels[start + 2]), Float(pixels[start + 3])) / 255
        var result = SIMD4<Float>.zero
        if let source {
            switch mode {
            case .normal: result = source + under * (1 - source.w)
            case .copy: result = source
            case .softLight: result = Self.softLight(source, over: under)
            case .sourceIn: result = source * under.w
            case .destinationIn: result = under * source.w
            }
        }
        let mixed = (coverage < 1 ? under * (1 - coverage) + result * coverage : result) * 255
        for channel in 0 ..< 3 { pixels[start + channel] = UInt8(max(0, min(255, mixed[channel].rounded()))) }
        pixels[start + 3] = isOpaque ? 255 : UInt8(max(0, min(255, mixed.w.rounded())))
    }

    private static func softLight(_ source: SIMD4<Float>, over under: SIMD4<Float>) -> SIMD4<Float> {
        guard source.w > 0, under.w > 0 else { return source + under * (1 - source.w) }
        var result = source * (1 - under.w) + under * (1 - source.w)
        for channel in 0 ..< 3 {
            let top = source[channel] / source.w, below = under[channel] / under.w
            let value = below + (2 * top - 1) * below * (1 - below)
            result[channel] += value * source.w * under.w
        }
        result.w = source.w + under.w * (1 - source.w)
        return result
    }
}
