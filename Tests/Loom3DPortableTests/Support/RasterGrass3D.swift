@testable import Loom3D
import Foundation
import LoomSIMD

struct GrassSpans3D {
    static let rows = 32
    private var starts = [Int32](repeating: -1, count: RasterCards3D.letters * 8)
    private var spans: [SIMD2<Float>] = []
    private var shares: [Float] = []

    var bytes: Int {
        spans.capacity * MemoryLayout<SIMD2<Float>>.stride + shares.capacity * MemoryLayout<Float>.stride + starts.capacity * MemoryLayout<Int32>.stride
    }

    func share(_ start: Int) -> Float { shares[start / Self.rows] }

    mutating func start(_ key: Int, _ glyph: RasterGlyph3D, level: Int) -> Int {
        let known = starts[key * 8 + level]
        guard known < 0 else { return Int(known) }
        let start = spans.count
        starts[key * 8 + level] = Int32(start)
        spans.append(contentsOf: repeatElement(SIMD2(.infinity, -.infinity), count: Self.rows))
        for level in level...min(level + 1, 6) {
            let width = max(1, RasterGlyph3D.width >> level), height = max(1, RasterGlyph3D.height >> level)
            let size = SIMD2(Float(width), Float(height)), step = Float(1 << level) / SIMD2(Float(RasterGlyph3D.width), Float(RasterGlyph3D.height))
            for y in 0..<height {
                func isInk(_ x: Int) -> Bool { glyph.ink((SIMD2(Float(x), Float(y)) + 0.5) / size, SIMD2(step.x, 0), SIMD2(0, step.y)) > 0.25 }
                guard let first = (0..<width).first(where: isInk), let last = (first..<width).last(where: isInk) else { continue }
                let from = first == 0 ? -.infinity : (Float(first) - 0.51) / size.x, to = last == width - 1 ? .infinity : (Float(last) + 1.51) / size.x
                let bottom = y == height - 1 ? Self.rows - 1 : Self.row((Float(y) + 1.51) / size.y)
                for row in start + Self.row((Float(y) - 0.51) / size.y)...start + bottom {
                    spans[row] = SIMD2(min(spans[row].x, from), max(spans[row].y, to))
                }
            }
        }
        shares.append(spans[start...].reduce(0) { $0 + max(0, min($1.y, 1) - max($1.x, 0)) } / Float(Self.rows))
        return start
    }

    @inline(__always)
    private static func row(_ v: Float) -> Int { Int((v * Float(rows)).clamped(0...Float(rows - 1))) }

    @inline(__always)
    func span(_ start: Int, _ from: Float, _ to: Float) -> SIMD2<Float> {
        var row = start + Self.row(min(from, to)), span = spans[row]
        let last = start + Self.row(max(from, to))
        while row < last {
            row += 1
            span = SIMD2(min(span.x, spans[row].x), max(span.y, spans[row].y))
        }
        return span
    }
}

struct GrassRows3D {
    private let all: SIMD2<Float>
    private let spans: Int
    private let slack: Float
    private let base, dx, dy, slope, reach: F4

    @inline(never)
    init(_ box: Range<Int>, base: F4, dx: F4, dy: F4, spans: Int, _ size: SIMD2<Float>) {
        func magnitude(_ v: F4) -> F4 { pointwiseMax(v, -v) }
        (all, self.spans) = (SIMD2(Float(box.lowerBound), Float(box.upperBound)), spans)
        (self.base, self.dx, self.dy) = (base, dx, dy)
        let largest: F4 = magnitude(base) + magnitude(dx) * size.x + magnitude(dy) * size.y
        slack = max(largest.x, largest.y, largest.z) * 4e-6
        slope = Self.edges(dx)
        let down = Self.edges(dy)
        var farthest = F4(repeating: -.infinity)
        for i in 0..<4 { farthest = pointwiseMax(farthest, slope * RasterLane3D.samplesX[i] + down * RasterLane3D.samplesY[i]) }
        reach = farthest + slack
    }

    @inline(__always)
    private static func edges(_ v: F4) -> F4 { F4(v.x, v.z - v.x, v.y, v.z - v.y) }

    @inline(__always)
    private static func cut(_ range: SIMD2<Float>, _ start: F4, _ slope: F4) -> SIMD2<Float> {
        let edges = -start / slope
        let first = F4(repeating: range.x).replacing(with: edges - 1, where: (slope .> 0) .& (edges - 1 .> range.x))
        let last = F4(repeating: range.y).replacing(with: edges + 2, where: (slope .< 0) .& (edges + 2 .< range.y))
        return SIMD2(max(max(first.x, first.y), max(first.z, first.w)), min(min(last.x, last.y), min(last.z, last.w)))
    }

    @inline(never)
    func columns(_ y: Int, _ table: GrassSpans3D) -> Range<Int> {
        let row = base + dy * Float(y)
        var range = Self.cut(all, Self.edges(row) + reach, slope)
        guard range.x < range.y else { return 0..<0 }
        let at = row + (dx + dy) * 0.5, a = at + dx * range.x, b = at + dx * range.y, nearest = min(a.z, b.z)
        if nearest > slack, max(a.z, b.z) < .infinity {
            let v = a.y / a.z, w = b.y / b.z, error = slack / nearest
            let span = table.span(spans, min(v, w) - error, max(v, w) + error)
            guard span.x < span.y else { return 0..<0 }
            var start = F4(repeating: 1), slope = F4.zero
            if span.x > -.infinity { (start.x, slope.x) = (at.x - span.x * at.z + slack, dx.x - span.x * dx.z) }
            if span.y < .infinity { (start.y, slope.y) = (span.y * at.z - at.x + slack, span.y * dx.z - dx.x) }
            range = Self.cut(range, start, slope)
            guard range.x < range.y else { return 0..<0 }
        }
        return Int(range.x)..<Int(range.y)
    }
}

extension RasterCards3D {
    func addGrass(_ fields: [(Node3D, GlyphGrass3D)], _ scene: Scene3DModel, _ view: SceneView3D, _ frame: inout RasterFrame3D, mask: SceneGlyph3D) {
        var pushers: [F3] = []
        for p in scene.grassPushers {
            guard let node = scene.node(p.id), node.shown else { continue }
            let at = node.worldPosition
            pushers.append(F3(at.x, at.z, p.radius))
        }
        var available = max(65_536, frame.width * frame.height * 16)
        for (i, field) in fields.enumerated() {
            let share = available / (fields.count - i)
            let set = frame.asciiSets?.index(field.0) ?? 0
            available -= add(field.0, field.1, scene, view, pushers: pushers, half: frame.half, mask: mask, budget: share, asciiSet: set)
        }
    }

    private static func coprimeStep(_ count: Int) -> Int {
        var step = max(1, Int(Double(count) * ((5.0.squareRoot() - 1) / 2)))
        while step > 1 {
            var a = count, b = step
            while b != 0 { (a, b) = (b, a % b) }
            if a == 1 { break }
            step -= 1
        }
        return step
    }

    private static func bend(_ pushers: [F3], at root: F3) -> F3 {
        var bend = F3.zero
        for p in pushers {
            let d = SIMD2(root.x - p.x, root.z - p.y), distance = simd_length(d)
            guard distance < p.z, distance >= 1e-3 else { continue }
            let f = 1 - distance / p.z
            bend += F3(d.x / distance, 1, d.y / distance) * (f * f)
        }
        return bend
    }

    private func add(_ node: Node3D, _ grass: GlyphGrass3D, _ scene: Scene3DModel, _ view: SceneView3D, pushers: [F3], half: SIMD2<Float>, mask: SceneGlyph3D, budget: Int, asciiSet: UInt8) -> Int {
        let step = Self.coprimeStep(grass.cards.count)
        var area = budget, index = 0
        let matrix = node.instance, axis = matrix.columns.1
        let scale = simd_length(F3(axis.x, axis.y, axis.z)), color = Scene3DModel.rgb(node.color)
        let live = grass.live, start = count, phases = view.phases
        let time = Float(scene.time.truncatingRemainder(dividingBy: ScenePhases3D.clockWrap))
        let clock = scene.time * Double(live.rate) * 2 * .pi + phases.gustTurns * Double(live.wind) * 1.5
        let cycle = Float(clock.truncatingRemainder(dividingBy: 2 * .pi))
        var surface = RasterSurface3D(material: 1, roughness: 0, metalness: 0)
        (surface.receives, surface.asciiStyle, surface.asciiSet) = (node.receiveShadow, node.asciiStyle & 7, asciiSet)
        let look = add(surface)
        for _ in grass.cards.indices {
            let card = grass.cards[index]
            index += step
            if index >= grass.cards.count { index -= grass.cards.count }
            let key = Int(card.glyph & 255) + grass.weight * 256
            guard let glyph = glyph(key, codes: scene.glyphCodes, mask: mask) else { continue }
            let at = matrix * F4(card.x, card.y, card.z, 1), root = F3(at.x, at.y, at.z)
            let toEye = view.eye - root, h = card.height * scale
            let facing = simd_length(toEye) > 1e-4 ? simd_normalize(toEye) : F3(0, 0, 1)
            let side = simd_cross(F3(0, 1, 0), facing)
            let right = simd_length(side) > 1e-3 ? simd_normalize(side) : F3(1, 0, 0)
            let up = simd_normalize(simd_cross(facing, right))
            let phase = Float(card.glyph >> 24) / 255 * 6.2831
            let sway = sin(Float(phases.sway) + root.x * 0.7 + root.z * 0.4 + phase) * 0.12 * grass.sway * Float(phases.gust)
            let push = Self.bend(pushers, at: root)
            var wave: Float = 0
            if live.enabled {
                let motion = simd_length(SIMD2(push.x, push.z)) + push.y
                wave = sin(cycle + live.wind * 1.5 * phases.gustWave(root, time) + live.motion * motion * 3 + phase)
            }
            let bent = F3(push.x, -min(push.y, 1) * 0.45, push.z)
            let rise = (up * (1 + 0.08 * wave) + right * sway + bent) * h
            let across = right * (0.625 * h), tint = color * Scene3DModel.rgb(card.color) * (1 + 0.12 * wave)
            guard let blade = RasterCard3D(origin: root + rise - across * 0.5, across: across, down: -rise, tint: F4(tint, 1),
                                           surface: look, glyph: glyph, projection: view.viewProj, half: half) else { continue }
            add(blade, key: key, within: &area, size: half * 2)
            if area == 0 { break }
        }
        if count > start, grass.sway > 0 || live.rate > 0 { animating = true }
        return budget - area
    }
}
