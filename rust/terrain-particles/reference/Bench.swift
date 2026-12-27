import Dispatch
import Foundation
@testable import Loom3D
@testable import LoomCore

private let terrainPageSize = 16
private let terrainParallelBuilders = 4

private enum Workload: String, CaseIterable {
    case terrain
    case terrainParallel = "terrain-parallel"
    case collision = "particles-collision"
    case control = "particles-control"
    case obstacles = "particles-obstacles"
}

private struct Result: Encodable {
    let count: Int
    let payload_bytes: Int
    let checksum: String
    var height_samples: Int?
    var packed_words: Int?
    var triangles: Int?
    var splash_cards: Int?
}

private struct Measurement: Encodable {
    let samples_ns: [UInt64]
    let peak_rss_kib: Int?
    let threads: Int
    let result: Result
}

private struct Checksum {
    private var bits: UInt64 = 0xcbf29ce484222325

    mutating func add(_ word: UInt32) {
        bits = (bits ^ UInt64(word)) &* 0x100000001b3
    }

    mutating func add(_ vector: F3) {
        add(vector.x.bitPattern)
        add(vector.y.bitPattern)
        add(vector.z.bitPattern)
    }

    var hex: String { String(format: "%016llx", bits) }
}

private struct TerrainPage {
    let words: [UInt32]
    let tiles: [MeshEntry]
}

private final class TerrainPages {
    private let lock = NSLock()
    private var pages: [TerrainPage]

    init(count: Int) {
        pages = Array(repeating: TerrainPage(words: [], tiles: []), count: count)
    }

    func store(_ page: TerrainPage, at index: Int) {
        lock.lock()
        pages[index] = page
        lock.unlock()
    }

    var ordered: [TerrainPage] {
        lock.lock()
        defer { lock.unlock() }
        return pages
    }
}

private struct TerrainOutput {
    let heights: [Float]
    let pages: [TerrainPage]

    func summarize(size: Int) -> Result {
        var checksum = Checksum()
        var count = 0, words = 0, triangles = 0
        for height in heights { checksum.add(height.bitPattern) }
        for page in pages {
            words += page.words.count
            for word in page.words { checksum.add(word) }
            for tile in page.tiles {
                count += 1
                triangles += tile.triangles
                checksum.add(tile.lo)
                checksum.add(tile.hi)
                checksum.add(UInt32(tile.triangles))
                checksum.add(tile.vertexOffset)
            }
        }
        let chunks = size / TerrainGrid.chunkSide
        precondition(heights.count == (size + 1) * (size + 1) && count == chunks * chunks && words == count * TerrainTile.smoothWordCount)
        return Result(count: count, payload_bytes: 4 * (heights.count + words + count * 8), checksum: checksum.hex,
                      height_samples: heights.count, packed_words: words, triangles: triangles)
    }
}

private func terrainGrid(size: Int) -> TerrainGrid {
    let height = LoomRecord([
        "case": .string("noise"), "seed": .int(93), "amplitude": .int(28), "scale": .int(37), "octaves": .int(5)
    ])
    let stops: [(Int, String)] = [(2, "#344c56"), (8, "#799351"), (14, "#456938"), (20, "#78706a"), (26, "#e5e3d6")]
    return TerrainGrid(LoomRecord([
        "size": .list([.int(size), .int(size)]), "cell": .double(0.75), "style": .string("smooth"),
        "height": .record(height), "steep": .string("#796b60"),
        "colors": .list(stops.map { .list([.int($0.0), .string($0.1)]) })
    ]), trust: .app, prepare: false)
}

private func buildTerrainPage(_ grid: TerrainGrid, _ indices: Range<Int>) -> TerrainPage {
    #if LOOM_TERRAIN_BRIDGE
    let rows = TerrainTile.smoothPage(grid, Array(indices), heights: grid.samples!.heights)
    return TerrainPage(words: rows.first?.entry.terrainPage?.terrainWords ?? [], tiles: rows.map(\.entry))
    #else
    var words: [UInt32] = [], tiles: [MeshEntry] = []
    words.reserveCapacity(indices.count * TerrainTile.smoothWordCount)
    tiles.reserveCapacity(indices.count)
    for index in indices {
        let offset = UInt32(words.count)
        let tile = TerrainTile(grid, chunk: index).appendSmooth(to: &words)
        tile.vertexOffset = offset
        tiles.append(tile)
    }
    return TerrainPage(words: words, tiles: tiles)
    #endif
}

private func terrainPageCount(_ chunks: Int) -> Int {
    (chunks + terrainPageSize - 1) / terrainPageSize
}

@inline(never)
private func buildTerrain(_ input: TerrainGrid, parallel: Bool) -> TerrainOutput {
    var prepared = input
    let heights = prepared.makeHeights()
    prepared.useHeights(heights)
    let grid = prepared
    let chunks = grid.chunksX * grid.chunksZ
    let pageCount = terrainPageCount(chunks)
    func page(_ index: Int) -> TerrainPage {
        let start = index * terrainPageSize
        return buildTerrainPage(grid, start..<min(start + terrainPageSize, chunks))
    }
    if parallel {
        let pages = TerrainPages(count: pageCount)
        let builders = terrainParallelBuilders
        for start in stride(from: 0, to: pageCount, by: builders) {
            DispatchQueue.concurrentPerform(iterations: min(builders, pageCount - start)) { lane in
                let index = start + lane
                pages.store(page(index), at: index)
            }
        }
        return TerrainOutput(heights: heights, pages: pages.ordered)
    }
    return TerrainOutput(heights: heights, pages: (0..<pageCount).map(page))
}

private func prepareParticles(collide: Bool, obstacles: Bool, count: Int) -> (ParticlesGPU, ParticleHeights3D?, Int) {
    let heights: ParticleHeights3D?
    if collide {
        let scene = Scene3DModel()
        if obstacles {
            let boxes: [(F3, F3)] = [
                (F3(-6, -0.5, -12), F3(-2, 2.5, 6)),
                (F3(-3, 0.5, -3), F3(1.5, 3.75, 4)),
                (F3(2, -3, 0), F3(12, 1.125, 6)),
            ]
            scene.nodes = boxes.map { lo, hi in
                let node = Node3D(Element(node: 0, kind: .rect, scope: .empty))
                node.kind = .mesh
                node.hasBounds = true
                node.lo = lo
                node.hi = hi
                return node
            }
        }
        let ground = ParticleHeights3D()
        ground.rebuild(scene: scene, center: .zero, cell: 0.75)
        heights = ground
    } else {
        heights = nil
    }
    var spec = ParticlesSpec3D(nil)
    spec.count = count
    spec.seed = 0x5326a80d
    spec.area = F3(24, 4, 24)
    spec.velocityLow = F3(-1, -8, -0.75)
    spec.velocityHigh = F3(1, -4, 0.75)
    spec.gravity = F3(0, -9.81, 0)
    spec.wind = 0.6
    spec.drag = 0.35
    spec.wander = 0.2
    spec.life = SIMD2(1.75, 2.5)
    spec.cycle = SIMD2(2.5, 3.25)
    spec.size = SIMD2(0.08, 0.03)
    spec.stretch = 0.12
    spec.colorStart = 0xfff0d7b0
    spec.colorEnd = 0xffae8050
    spec.glyphs = Array("|!i".utf8)
    spec.spin = SIMD2(-0.2, 0.2)
    spec.farFade = 0.7
    spec.collide = collide
    spec.bounce = 0.25
    spec.splashGlyphs = Array(".,'".utf8)
    spec.splashCount = 3
    spec.splashSize = 0.09
    spec.splashLife = 0.35
    let system = ParticlesGPU(spec, count: spec.count, centre: F3(0, 7, 0), windVelocity: F3(1.25, 0, -0.5), heights: heights)
    let capacity = count * (1 + (spec.hasSplashes ? spec.splashCount : 0))
    return (system, heights, capacity)
}

private final class ParticleWork {
    #if LOOM_TERRAIN_BRIDGE
    private let step = ParticleFlight3D()
    #endif

    @inline(never)
    func run(_ system: ParticlesGPU, heights: ParticleHeights3D?, into cards: inout [ParticleCard3D]) {
        let time = 4096 + 37.25, eye = F3(0, 9, 18), right = F3(1, 0, 0), up = F3(0, 1, 0)
        #if LOOM_TERRAIN_BRIDGE
        step.begin(time: time, eye: eye, right: right, up: up)
        step.append(system)
        step.forEachCard(heights: heights) { card, _ in cards.append(card) }
        #else
        let flight = ParticleFlight3D(system, heights: heights, time: time, eye: eye, right: right, up: up)
        for index in 0..<flight.count {
            flight.forEachCard(index) { cards.append($0) }
        }
        #endif
    }
}

private func summarizeParticles(_ cards: [ParticleCard3D], collide: Bool) -> Result {
    var checksum = Checksum()
    var splashes = 0
    for card in cards {
        checksum.add(card.centre)
        checksum.add(card.across)
        checksum.add(card.along)
        checksum.add(card.color)
        checksum.add(UInt32(card.code))
        checksum.add(card.isNarrow ? 1 : 0)
        if card.code == 46 || card.code == 44 || card.code == 39 { splashes += 1 }
    }
    precondition(!cards.isEmpty && (collide ? splashes > 0 && splashes < cards.count : splashes == 0))
    return Result(count: cards.count, payload_bytes: cards.count * (12 * 4 + 2), checksum: checksum.hex, splash_cards: splashes)
}

private func peakRSS() -> Int? {
    guard let status = try? String(contentsOfFile: "/proc/self/status", encoding: .utf8),
          let line = status.split(separator: "\n").first(where: { $0.hasPrefix("VmHWM:") }) else { return nil }
    return line.split(whereSeparator: \.isWhitespace).dropFirst().first.flatMap { Int($0) }
}

private func measure<Output>(_ warmup: Int, _ count: Int, threads: Int = 1, prepare: () -> Void = {},
                             run: () -> Output, summarize: (Output) -> Result) -> Measurement {
    var samples: [UInt64] = []
    samples.reserveCapacity(count)
    for index in 0..<(warmup + count) {
        prepare()
        let start = DispatchTime.now()
        let output = run()
        let elapsed = DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds
        if index >= warmup { samples.append(elapsed) }
        if samples.count == count {
            let result = summarize(output)
            return Measurement(samples_ns: samples, peak_rss_kib: peakRSS(), threads: threads, result: result)
        }
    }
    preconditionFailure("At least one sample is required")
}

@main
private enum Bench {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 4, let workload = Workload(rawValue: args[1]),
              let warmup = Int(args[2]), (0...1000).contains(warmup),
              let count = Int(args[3]), (1...10000).contains(count) else {
            let workloads = Workload.allCases.map(\.rawValue).joined(separator: "|")
            FileHandle.standardError.write(Data("Usage: Bench <\(workloads)> <warmup> <samples>\n".utf8))
            Foundation.exit(2)
        }

        let small = ProcessInfo.processInfo.environment["LOOM_BENCH_SMALL"] == "1"
        let measurement: Measurement
        switch workload {
        case .terrain, .terrainParallel:
            let size = small ? 32 : 512
            let grid = terrainGrid(size: size)
            let parallel = workload == .terrainParallel
            let builders = parallel ? min(terrainParallelBuilders, terrainPageCount(grid.chunksX * grid.chunksZ)) : 1
            #if LOOM_TERRAIN_BRIDGE
            let threads = max(builders, small ? 1 : 2)
            #else
            let threads = builders
            #endif
            measurement = measure(warmup, count, threads: threads, run: { buildTerrain(grid, parallel: parallel) },
                                  summarize: { $0.summarize(size: size) })
        case .collision, .control, .obstacles:
            let collide = workload != .control
            let (system, heights, capacity) = prepareParticles(collide: collide, obstacles: workload == .obstacles,
                                                               count: small ? 128 : 20_000)
            var cards: [ParticleCard3D] = []
            cards.reserveCapacity(capacity)
            let work = ParticleWork()
            #if LOOM_TERRAIN_BRIDGE
            let threads = !small && collide ? 2 : 1
            #else
            let threads = 1
            #endif
            measurement = measure(warmup, count, threads: threads, prepare: { cards.removeAll(keepingCapacity: true) }, run: {
                work.run(system, heights: heights, into: &cards)
                return cards
            }, summarize: { summarizeParticles($0, collide: collide) })
        }
        let payload = try JSONEncoder().encode(measurement)
        print(String(decoding: payload, as: UTF8.self))
    }
}
