@testable import Loom3D
import LoomCore

private let terrainStops: [(Int, String)] = [
    (2, "#344c56"), (8, "#799351"), (14, "#456938"), (20, "#78706a"), (26, "#e5e3d6")
]

private func comparisonGrid(width: Int, depth: Int, cell: Float, step: Float,
                            blocks: Bool, colors: Bool, heights: [Float]) -> TerrainGrid {
    var record: [String: Value] = [
        "size": .list([.int(width), .int(depth)]), "cell": .double(Double(cell)),
        "step": .double(Double(step)), "style": .string(blocks ? "blocks" : "smooth")
    ]
    if colors {
        record["colors"] = .list(terrainStops.map { .list([.int($0.0), .string($0.1)]) })
        record["steep"] = .string("#796b60")
    }
    var grid = TerrainGrid(LoomRecord(record), trust: .app, prepare: false)
    grid.useHeights(heights)
    return grid
}

private func terrainEntry(_ writer: inout CompareWriter, _ name: String, _ entry: MeshEntry) throws {
    try writer.floats("\(name).lo", [entry.lo.x, entry.lo.y, entry.lo.z])
    try writer.floats("\(name).hi", [entry.hi.x, entry.hi.y, entry.hi.z])
    try writer.words("\(name).layout", [UInt32(entry.triangles), entry.vertexOffset])
}

private func comparisonHeights(_ grid: TerrainGrid) -> [Float] {
    (0...grid.depth).flatMap { z in (0...grid.width).map { x in grid.raw(x, z) } }
}

private func terrainCase(_ writer: inout CompareWriter, _ name: String, _ input: TerrainGrid) throws {
    var grid = input
    let original = comparisonHeights(grid)
    try writer.floats("\(name).heights", original)
    let queries: [(Float, Float)] = [(0, 0), (1, 1), (0.125, 0.0625), (0.75, 0.875),
                                     (0.5, 0.5), (1.125, 0.5), (-0.125, 0.5), (.infinity, 0)]
    for (index, (u, v)) in queries.enumerated() {
        let label = "\(name).surface-\(index)"
        let x = grid.originX + u * Float(grid.width) * grid.cell
        let z = grid.originZ + v * Float(grid.depth) * grid.cell
        if let sample = grid.surface(x, z) {
            try writer.floats(label, [sample.height, sample.normal.x, sample.normal.y, sample.normal.z])
        } else {
            try writer.words(label, [UInt32]())
        }
    }
    for chunk in 0..<(grid.chunksX * grid.chunksZ) {
        let tile = TerrainTile(grid, chunk: chunk)
        let label = "\(name).tile-\(chunk)"
        var halo: [Float] = []
        for z in (tile.z.lowerBound - 1)...(tile.z.upperBound + 1) {
            for x in (tile.x.lowerBound - 1)...(tile.x.upperBound + 1) {
                halo.append(tile.height(x, z))
            }
        }
        try writer.floats("\(label).halo", halo)
        try writer.mesh("\(label).mesh", tile.mesh())
        var words: [UInt32] = []
        let entry = grid.blocks ? tile.blockEntry() : tile.appendSmooth(to: &words)
        try terrainEntry(&writer, "\(label).packed", entry)
        try writer.words("\(label).words", entry.terrainWords ?? words)
    }
    let scaled = M4(columns: (
        SIMD4(2, 0, 0, 0), SIMD4(0, 0.5, 0, 0), SIMD4(0, 0, 0.25, 0), SIMD4(0.25, 0, 0.5, 1)
    ))
    var strokes: [(Float, Float, Float, Float, M4)] = [
        (0, 0, 1.5, 0.03125, M3D.identity),
        (0.125, 0, 2.5, -0.75, M3D.identity),
        (1, -0.25, 2.25, 1.25, scaled),
        (grid.originX, grid.originZ, 0.125, 4096, M3D.identity),
        (0, 0, 0, 0.625, M3D.identity),
        (100_000, -100_000, 1.5, 1.25, M3D.identity)
    ]
    if name == "seams" {
        let rotated = M4(columns: (
            SIMD4(0, 0, 2, 0), SIMD4(0, 0.5, 0, 0), SIMD4(-0.5, 0, 0, 0), SIMD4(0.25, 0, 0.5, 1)
        ))
        let sheared = M4(columns: (
            SIMD4(1, 0, 0, 0), SIMD4(0, 2, 0, 0), SIMD4(0.5, 0, 1, 0), SIMD4(-0.25, 0, 0.5, 1)
        ))
        strokes.append((0, -0.25, 2.25, 0.375, rotated))
        strokes.append((4.8125, 11.375, 1.125, -0.625, sheared))
    }
    for (index, (x, z, radius, amount, transform)) in strokes.enumerated() {
        let dirty = grid.sculpt(x: x, z: z, radius: radius, amount: amount, transform: transform).sorted()
        let label = "\(name).sculpt-\(index)"
        try writer.words("\(label).dirty", dirty.lazy.map(UInt32.init))
        try writer.floats("\(label).heights", comparisonHeights(grid))
        for chunk in dirty {
            let tile = TerrainTile(grid, chunk: chunk)
            if tile.fullSmooth {
                #if LOOM_TERRAIN_BRIDGE
                final class Upload: TerrainUpload3D { let vertexBytes = 0 }
                let base = TerrainBaseVertices(upload: Upload(), offset: 0x4455)
                let edited = TerrainTile.smoothPage(grid, [chunk], heights: grid.samples!.heights,
                                                    base: base, offsets: [base.offset], original: original)
                guard let page = edited.first?.entry.terrainPage, page.terrainBase != nil,
                      let patch = page.terrainWords else { throw CompareError("Missing terrain patch for tile \(chunk)") }
                let edits: [UInt32] = [301] + patch
                #else
                var words: [UInt32] = [101, 201], edits: [UInt32] = [301]
                _ = tile.appendSmooth(to: &words)
                tile.appendEdit(original: original, source: 0x4455, packed: words, offset: 2, to: &edits)
                #endif
                try writer.words("\(label).tile-\(chunk).edits", edits)
            }
        }
    }
}

func writeTerrain(_ writer: inout CompareWriter, _ rng: inout CompareRNG) throws {
    try writer.words("index-full", TerrainTile.fullIndices)
    try writer.words("index-strip", TerrainTile.stripIndices.lazy.map(UInt32.init))
    try writer.words("index-quad", TerrainTile.quadIndices.lazy.map(UInt32.init))
    let noise = TerrainNoise(seed: 93, amplitude: 28, scale: 37, octaves: 5)
    let noises = [
        noise,
        TerrainNoise(seed: .max, amplitude: 1, scale: 0.01, octaves: 8),
        TerrainNoise(seed: 0x8000_0000, amplitude: 1024, scale: 65_536, octaves: 1),
        TerrainNoise(seed: 0, amplitude: 0, scale: 2, octaves: 4)
    ]
    let points: [(Float, Float)] = [(0, 0), (-1.25, 2.25), (16.5, -37.75), (1024, 512), (0.25, 0.125)]
    for (index, item) in noises.enumerated() {
        try writer.floats("noise-\(index).point", points.map { item.height($0.0, $0.1) })
        try writer.floats("noise-\(index).rows", item.heights(width: 6, depth: 9, cell: 0.75))
    }
    let cases: [(String, Int, Int, Float, Float, Bool, Bool)] = [
        ("flat-minimal", 1, 1, 100, 0.01, true, false),
        ("signed-zeros", 1, 1, 1, 0.5, false, false),
        ("thin-x", 1, 37, 0.3, 0.5, false, true),
        ("thin-z", 37, 1, 0.01, 0.3, true, true),
        ("plateau", 32, 32, 0.75, 0.5, true, true),
        ("seams", 65, 35, 0.75, 0.5, false, true),
        ("block-seams", 63, 67, 1, 0.5, true, true)
    ]
    for (name, width, depth, cell, step, blocks, colors) in cases {
        let heights: [Float]
        switch name {
        case "flat-minimal": heights = [1, 1, 1, 1]
        case "signed-zeros": heights = [-0.0, 0.0, -0.0, 0.0]
        case "plateau":
            heights = (0..<((width + 1) * (depth + 1))).map {
                (7..<25).contains($0 % (width + 1)) && (9..<22).contains($0 / (width + 1)) ? 5 : 3
            }
        default: heights = noise.heights(width: width, depth: depth, cell: cell)
        }
        let grid = comparisonGrid(width: width, depth: depth, cell: cell, step: step,
                                  blocks: blocks, colors: colors, heights: heights)
        try terrainCase(&writer, name, grid)
    }
    for index in 0..<12 {
        let width = 1 + Int(rng.nextUInt32() % 39), depth = 1 + Int(rng.nextUInt32() % 36)
        let cell = 0.125 + rng.unitFloat() * 1.5, step = 0.125 + rng.unitFloat()
        let heights: [Float] = (0..<((width + 1) * (depth + 1))).map { _ in
            if index % 3 == 0 { return (Float(rng.nextUInt32() % 17) - 4) * 0.5 }
            return rng.unitFloat() * 35 - 4
        }
        let grid = comparisonGrid(width: width, depth: depth, cell: cell, step: step,
                                  blocks: index % 2 == 0, colors: index % 4 != 0, heights: heights)
        try terrainCase(&writer, "random-\(index)", grid)
    }
    let heights = noise.heights(width: 512, depth: 512, cell: 0.75)
    try writer.floats("heavy.heights", heights)
    let grid = comparisonGrid(width: 512, depth: 512, cell: 0.75, step: 0.5,
                              blocks: false, colors: true, heights: heights)
    for start in stride(from: 0, to: grid.chunksX * grid.chunksZ, by: 16) {
        var words: [UInt32] = [], entries: [MeshEntry] = []
        words.reserveCapacity(16 * TerrainTile.smoothWordCount)
        for chunk in start..<start + 16 {
            let offset = UInt32(words.count)
            let entry = TerrainTile(grid, chunk: chunk).appendSmooth(to: &words)
            entry.vertexOffset = offset
            entries.append(entry)
        }
        try writer.words("heavy.page-\(start / 16).words", words)
        for (index, entry) in entries.enumerated() {
            try terrainEntry(&writer, "heavy.tile-\(start + index)", entry)
        }
    }
}
