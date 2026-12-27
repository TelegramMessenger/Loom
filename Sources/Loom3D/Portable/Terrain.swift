import CLoomBridge
import Loom3DPhysics
import LoomCore
import LoomSIMD

struct TerrainNoise {
    let seed: UInt32
    let amplitude: Float
    let scale: Float
    let octaves: Int

    private func lattice(_ x: Int, _ z: Int) -> Float {
        var bits = seed ^ (UInt32(truncatingIfNeeded: x) &* 0x9E3779B1) ^ (UInt32(truncatingIfNeeded: z) &* 0x85EBCA77)
        bits ^= bits >> 16
        bits &*= 0x7FEB352D
        bits ^= bits >> 15
        bits &*= 0x846CA68B
        bits ^= bits >> 16
        return Float(bits >> 8) * (1 / 16777216)
    }

    func height(_ x: Float, _ z: Float) -> Float {
        var u = x / scale, v = z / scale
        guard LoomTerrainLimits.octaves.contains(octaves), LoomTerrainLimits.amplitude.contains(Double(amplitude)),
              scale >= Float(LoomTerrainLimits.wavelength.lowerBound), scale <= Float(LoomTerrainLimits.wavelength.upperBound) else { return 0 }
        let limit = Float(Int.max) / Float(1 << (octaves - 1))
        guard abs(u) < limit, abs(v) < limit else { return 0 }
        var sum: Float = 0, total: Float = 0, weight: Float = 1
        for _ in 0..<octaves {
            let i = Int(u.rounded(.down)), j = Int(v.rounded(.down))
            let a = TerrainGrid.ease(u - Float(i)), b = TerrainGrid.ease(v - Float(j))
            let p = lattice(i, j), q = lattice(i, j + 1)
            let near = p + (lattice(i + 1, j) - p) * a
            let far = q + (lattice(i + 1, j + 1) - q) * a
            sum += (near + (far - near) * b) * weight
            total += weight
            weight *= 0.5
            u *= 2
            v *= 2
        }
        return (sum / total) * amplitude
    }

    func heights(width: Int, depth: Int, cell: Float) -> [Float] {
        let dimensions = 0...LoomTerrainLimits.cells(.app)
        guard dimensions.contains(width), dimensions.contains(depth) else { return [] }
        let noise = LoomTerrainNoise(seed: seed, amplitude: amplitude, scale: scale, octaves: UInt32(clamping: octaves))
        let count = (width + 1) * (depth + 1)
        var heights = [Float](repeating: 0, count: count)
        guard loom_terrain_make_heights(noise, UInt32(width), UInt32(depth), cell, &heights, count) == LOOM_BRIDGE_DONE else {
            return [Float](repeating: 0, count: count)
        }
        return heights
    }
}

struct TerrainGrid {
    enum Source {
        case flat(Float)
        case grid([Value])
        case noise(TerrainNoise)
    }

    static let chunkSide = P3HeightSamples.patchSide
    let width: Int
    let depth: Int
    let cell: Float
    let step: Float
    let blocks: Bool
    let source: Source
    let stops: [(height: Float, rgb: F3)]
    let steep: F3?
    let bridgeGrid: LoomTerrainGrid
    let bridgeStops: [LoomTerrainStop]
    var samples: P3HeightSamples?

    static func bounded(_ value: Value?, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
        guard let d = value?.asDouble, d.isFinite else { return fallback }
        return max(range.lowerBound, min(range.upperBound, d))
    }

    init(_ record: LoomRecord, trust: LoomTrust, prepare: Bool = true) {
        let limit = Double(LoomTerrainLimits.cells(trust))
        let height = record["height"]?.asRecord
        let rows = height?["_0"]?.asList
        let dims = record["size"]?.asList
        func dimension(_ index: Int, _ samples: Int?) -> Int {
            let fallback = min(limit, Double(max(1, (samples ?? 33) - 1)))
            return Int(Self.bounded(dims.flatMap { index < $0.count ? $0[index] : nil }, fallback, 1...limit))
        }
        width = dimension(0, rows?.first?.asList?.count)
        depth = dimension(1, rows?.count)
        cell = Float(Self.bounded(record["cell"], 1, LoomTerrainLimits.spacing))
        step = Float(Self.bounded(record["step"], 0.5, LoomTerrainLimits.spacing))
        blocks = record["style"]?.asString == "blocks"
        switch height?["case"]?.asString {
        case "grid": source = .grid(rows ?? [])
        case "noise":
            let seed = Int32(Self.bounded(height?["seed"], 0, Double(Int32.min)...Double(Int32.max)))
            source = .noise(TerrainNoise(seed: UInt32(bitPattern: seed),
                amplitude: Float(Self.bounded(height?["amplitude"], 1, LoomTerrainLimits.amplitude)),
                scale: Float(Self.bounded(height?["scale"], 16, LoomTerrainLimits.wavelength)),
                octaves: Int(Self.bounded(height?["octaves"], 4, 1...8))))
        default: source = .flat(Float(Self.bounded(height?["_0"], 0, LoomTerrainLimits.elevation)))
        }
        var colors: [Float: UInt32] = [:]
        for stop in (record["colors"]?.asList ?? []).prefix(LoomTerrainLimits.stops) {
            guard let pair = stop.asList, pair.count == 2, let h = pair[0].asDouble, h.isFinite else { continue }
            colors[Float(Self.bounded(pair[0], 0, LoomTerrainLimits.elevation))] = Scene3DModel.color(pair[1], 0xFFFF_FFFF)
        }
        let sorted = colors.sorted { $0.key < $1.key }
        let steepColor = record["steep"].map { Scene3DModel.color($0, 0xFFFF_FFFF) }
        stops = sorted.map { ($0.key, Scene3DModel.rgb($0.value)) }
        steep = steepColor.map(Scene3DModel.rgb)
        bridgeGrid = LoomTerrainGrid(width: UInt32(width), depth: UInt32(depth), cell: cell, step: step,
                                     blocks: blocks ? 1 : 0, has_steep: steepColor == nil ? 0 : 1, steep: steepColor ?? 0)
        bridgeStops = sorted.map { LoomTerrainStop(height: $0.key, color: $0.value) }
        if prepare { useHeights(makeHeights()) }
    }

    var chunksX: Int { (width + Self.chunkSide - 1) / Self.chunkSide }
    var chunksZ: Int { (depth + Self.chunkSide - 1) / Self.chunkSide }
    var originX: Float { -Float(width) * cell * 0.5 }
    var originZ: Float { -Float(depth) * cell * 0.5 }

    static func ease(_ t: Float) -> Float { t * t * (3 - 2 * t) }

    var preparesInBackground: Bool {
        if case .flat = source { return false }
        return width * depth > 4096
    }

    func makeHeights() -> [Float] {
        let columns = width + 1
        let count = columns * (depth + 1)
        switch source {
        case let .flat(h): return Array(repeating: h, count: count)
        case let .noise(noise):
            return noise.heights(width: width, depth: depth, cell: cell)
        case let .grid(rows):
            var heights = [Float](repeating: 0, count: count)
            for (z, value) in rows.prefix(depth + 1).enumerated() {
                guard let row = value.asList else { continue }
                for (x, h) in row.prefix(columns).enumerated() {
                    heights[z * columns + x] = Float(Self.bounded(h, 0, LoomTerrainLimits.elevation))
                }
            }
            return heights
        }
    }

    mutating func useHeights(_ heights: [Float]) {
        guard heights.count == (width + 1) * (depth + 1) else { return }
        samples = P3HeightSamples(heights, columns: width + 1, rows: depth + 1, step: blocks ? step : 0)
    }

    func raw(_ x: Int, _ z: Int) -> Float {
        samples!.heights[z * (width + 1) + x]
    }

    func elevation(_ h: Float) -> Float { blocks ? (h / step).rounded() * step : h }

    func sample(_ x: Int, _ z: Int) -> Float { elevation(raw(x, z)) }

    func point(_ x: Int, _ h: Float, _ z: Int) -> F3 {
        F3(originX + Float(x) * cell, h, originZ + Float(z) * cell)
    }

    func color(_ h: Float, up: Float) -> UInt32 {
        var rgb = stops.first?.rgb ?? F3(repeating: 1)
        if let first = stops.first, h > first.height {
            var next = 1
            while next < stops.count && h > stops[next].height { next += 1 }
            let below = stops[next - 1]
            rgb = below.rgb
            if next < stops.count { rgb += (stops[next].rgb - below.rgb) * ((h - below.height) / (stops[next].height - below.height)) }
        }
        if let steep { rgb += (steep - rgb) * Self.ease(max(0, min(1, (1 - up) * 2))) }
        let bytes = simd_clamp(rgb, .zero, F3(repeating: 1)) * Float(255) + F3(repeating: 0.5)
        return UInt32(bytes.x) | UInt32(bytes.y) << 8 | UInt32(bytes.z) << 16 | 0xFF00_0000
    }

    func coordinates(_ x: Float, _ z: Float) -> (Int, Int, Float, Float)? {
        let u = (x - originX) / cell, v = (z - originZ) / cell
        guard u >= 0, v >= 0, u <= Float(width), v <= Float(depth) else { return nil }
        let i = min(Int(u), width - 1), j = min(Int(v), depth - 1)
        return (i, j, u - Float(i), v - Float(j))
    }

    func surface(_ x: Float, _ z: Float) -> (height: Float, normal: F3)? {
        guard samples != nil, let (i, j, u, v) = coordinates(x, z) else { return nil }
        let limit = Float(LoomTerrainLimits.elevation.upperBound)
        let a = raw(i, j)
        guard abs(a) <= limit else { return nil }
        if blocks { return (elevation(a), F3(0, 1, 0)) }
        let b = raw(i + 1, j), c = raw(i, j + 1)
        guard abs(b) <= limit, abs(c) <= limit else { return nil }
        if u + v <= 1 {
            return (a + (b - a) * u + (c - a) * v, simd_normalize(F3(a - b, cell, a - c)))
        }
        let d = raw(i + 1, j + 1)
        guard abs(d) <= limit else { return nil }
        return (d + (c - d) * (1 - u) + (b - d) * (1 - v), simd_normalize(F3(c - d, cell, b - d)))
    }

    mutating func sculpt(x: Float, z: Float, radius: Float, amount: Float, transform: M4) -> Set<Int> {
        guard x.isFinite, z.isFinite, radius.isFinite, radius > 0, amount.isFinite, amount != 0 else { return [] }
        let up = transform.columns.1
        let scaleY = simd_length(F3(up.x, up.y, up.z))
        guard scaleY.isFinite, scaleY > 0 else { return [] }
        let bounds = M3D.transformBounds(transform, F3(originX, -1100, originZ), F3(-originX, 1100, -originZ))
        let local = M3D.transformBounds(transform.inverse, F3(x - radius, bounds.0.y, z - radius), F3(x + radius, bounds.1.y, z + radius))
        guard let samples else { return [] }
        func sampleCount(_ low: Float, _ high: Float, origin: Float, limit: Int) -> Int {
            guard low.isFinite, high.isFinite else { return 0 }
            let first = max(0, ((low - origin) / cell).rounded(.up))
            let last = min(Float(limit), ((high - origin) / cell).rounded(.down))
            return first <= last ? Int(last - first) + 1 : 0
        }
        let columns = sampleCount(local.0.x, local.1.x, origin: originX, limit: width)
        let rows = sampleCount(local.0.z, local.1.z, origin: originZ, limit: depth)
        guard columns > 0, rows > 0 else { return [] }
        let (a, b, c, d) = transform.columns
        let brush = LoomTerrainBrush(center: (x, z), radius: radius, amount: amount, scale_y: scaleY,
            local_min: (local.0.x, local.0.z), local_max: (local.1.x, local.1.z),
            world_x: (a.x, b.x, c.x, d.x), world_z: (a.z, b.z, c.z, d.z))
        var edits = [LoomTerrainHeightEdit](repeating: .init(), count: columns * rows)
        var dirty = [UInt32](repeating: 0, count: chunksX * chunksZ)
        let result = loom_terrain_sculpt(bridgeGrid, brush, samples.heights, samples.heights.count,
                                        &edits, edits.count, &dirty, dirty.count)
        guard result.status == LOOM_BRIDGE_DONE, result.edits >= 0, result.edits <= edits.count,
              result.dirty >= 0, result.dirty <= dirty.count else { return [] }
        for edit in edits.prefix(result.edits) {
            samples.setHeight(edit.height, at: Int(edit.index))
        }
        return Set(dirty.prefix(result.dirty).map(Int.init))
    }
}
