import LoomSIMD

struct TerrainTile {
    let grid: TerrainGrid
    let x: Range<Int>
    let z: Range<Int>
    private let stride: Int
    private let halo: [Float]

    init(_ grid: TerrainGrid, chunk: Int) {
        self.grid = grid
        let side = TerrainGrid.chunkSide
        let left = (chunk % grid.chunksX) * side, back = (chunk / grid.chunksX) * side
        x = left..<min(left + side, grid.width)
        z = back..<min(back + side, grid.depth)
        stride = x.count + 3
        var samples: [Float] = []
        samples.reserveCapacity(stride * (z.count + 3))
        if grid.blocks {
            let heights = grid.samples!.heights, step = grid.step, last = grid.width
            for j in (back - 1)...(z.upperBound + 1) {
                let row = min(max(j, 0), grid.depth) * (last + 1)
                for i in (left - 1)...(x.upperBound + 1) {
                    samples.append((heights[row + min(max(i, 0), last)] / step).rounded() * step)
                }
            }
        } else {
            let heights = grid.samples!.heights
            let first = max(0, left - 1)
            let last = min(grid.width, x.upperBound + 1)
            for j in (back - 1)...(z.upperBound + 1) {
                let row = min(max(j, 0), grid.depth) * (grid.width + 1)
                if left == 0 { samples.append(heights[row]) }
                samples.append(contentsOf: heights[(row + first)...(row + last)])
                if x.upperBound == grid.width { samples.append(heights[row + grid.width]) }
            }
        }
        halo = samples
    }

    func height(_ i: Int, _ j: Int) -> Float {
        halo[(j - z.lowerBound + 1) * stride + i - x.lowerBound + 1]
    }

    func mesh() -> MeshData {
        var mesh = grid.blocks ? blocks() : smooth()
        mesh.computeBounds()
        return mesh
    }

    static let fullIndices = smoothIndices(width: TerrainGrid.chunkSide, depth: TerrainGrid.chunkSide)

    static let stripIndices: [UInt16] = {
        let side = TerrainGrid.chunkSide
        var indices: [UInt16] = []
        for x in Swift.stride(from: 0, to: side, by: 8) {
            for z in 0..<side {
                for i in x...min(side, x + 8) {
                    let a = UInt16(z * (side + 1) + i)
                    indices.append(a)
                    indices.append(a + UInt16(side + 1))
                }
                indices.append(UInt16.max)
            }
        }
        return indices
    }()

    private static func smoothIndices(width: Int, depth: Int) -> [UInt32] {
        var indices: [UInt32] = []
        indices.reserveCapacity(width * depth * 6)
        let row = UInt32(width + 1)
        for z in 0..<depth {
            for x in 0..<width {
                let a = UInt32(z * (width + 1) + x)
                indices.append(contentsOf: [a, a + row, a + 1, a + 1, a + row, a + row + 1])
            }
        }
        return indices
    }

    var fullSmooth: Bool {
        !grid.blocks && x.count == TerrainGrid.chunkSide && z.count == TerrainGrid.chunkSide
    }

    static let quadIndices: [UInt16] = {
        var indices: [UInt16] = []
        let capacity = TerrainGrid.chunkSide * TerrainGrid.chunkSide * 5
        indices.reserveCapacity(capacity * 6)
        for quad in 0..<capacity {
            let a = UInt16(quad * 4)
            indices.append(contentsOf: [a, a + 1, a + 2, a, a + 2, a + 3])
        }
        return indices
    }()

    private static let aoBytes = VoxelMesher.aoLevels.map { UInt32($0 * 255) }
    private enum Face: UInt32 {
        case top, right, left, front, back

        var normal: F3 {
            switch self {
            case .top: return F3(0, 1, 0)
            case .right: return F3(1, 0, 0)
            case .left: return F3(-1, 0, 0)
            case .front: return F3(0, 0, 1)
            case .back: return F3(0, 0, -1)
            }
        }
    }

    private struct Quad {
        let x0: Int, z0: Int, x1: Int, z1: Int
        let top: Float, bottom: Float
        let face: Face
        let levels: UInt8

        func append(to mesh: inout MeshData, grid: TerrainGrid) {
            let a = grid.point(x0, top, z0)
            let b = grid.point(face == .top ? x0 : x1, top, z1)
            let c = grid.point(x1, bottom, z1)
            let d = grid.point(face == .top ? x1 : x0, bottom, z0)
            let rgb = grid.color(top, up: face == .top ? 1 : 0)
            func color(_ shift: Int) -> UInt32 {
                (rgb & 0xFFFFFF) | TerrainTile.aoBytes[Int(levels >> shift & 3)] << 24
            }
            mesh.quad(a, b, c, d, face.normal, (color(0), color(2), color(4), color(6)))
        }
    }

    private struct Palette {
        private(set) var words: [UInt32] = []
        private var levels: [UInt32: UInt32] = [:]
        private var recent = [UInt64](repeating: .max, count: 64)

        mutating func index(of height: Float, in grid: TerrainGrid) -> UInt32 {
            let bits = height.bitPattern, slot = Int((bits &* 0x9E37_79B1) >> 26)
            let known = recent[slot]
            if known >> 32 == UInt64(bits) { return UInt32(truncatingIfNeeded: known) }
            let count = UInt32(levels.count), index = levels[bits] ?? count
            recent[slot] = UInt64(bits) << 32 | UInt64(index)
            if index == count {
                levels[bits] = index
                words.append(bits)
                words.append(grid.color(height, up: 1))
                words.append(grid.color(height, up: 0))
            }
            return index
        }
    }

    func blockEntry() -> MeshEntry {
        let side = TerrainGrid.chunkSide + 1
        var words: [UInt32] = []
        for i in 0..<side { words.append(grid.point(x.lowerBound + i, 0, 0).x.bitPattern) }
        for j in 0..<side { words.append(grid.point(0, 0, z.lowerBound + j).z.bitPattern) }
        let ao = Self.aoBytes
        words.append(ao[0] | ao[1] << 8 | ao[2] << 16 | ao[3] << 24)
        words.append(0)
        let quads = self.quads(), left = x.lowerBound, back = z.lowerBound
        var palette = Palette()
        var low = Float.infinity, high = -Float.infinity
        words.reserveCapacity(words.count + quads.count * 2)
        for quad in quads {
            let from = (quad.x0 - left) | (quad.z0 - back) << 6, to = (quad.x1 - left) | (quad.z1 - back) << 6
            words.append(UInt32(from | to << 12) | quad.face.rawValue << 24)
            let top = palette.index(of: quad.top, in: grid), bottom = palette.index(of: quad.bottom, in: grid)
            words.append(top | bottom << 11 | UInt32(quad.levels) << 24)
            low = min(low, quad.bottom)
            high = max(high, quad.top)
        }
        if quads.count <= 3 {
            var tiny = MeshData()
            for quad in quads { quad.append(to: &tiny, grid: grid) }
            tiny.computeBounds()
            let entry = MeshEntry(tiny)
            entry.geometry = .terrain
            return entry
        }
        let entry = MeshEntry(lo: grid.point(x.lowerBound, low, z.lowerBound), hi: grid.point(x.upperBound, high, z.upperBound), triangles: quads.count * 2)
        words[2 * side + 1] = UInt32(words.count)
        words.append(contentsOf: palette.words)
        entry.geometry = .blockQuads
        entry.terrainWords = words
        return entry
    }

    private func smooth() -> MeshData {
        var m = MeshData()
        let row = UInt32(x.count + 1)
        m.vertices.reserveCapacity(Int(row) * (z.count + 1))
        m.indices = fullSmooth ? Self.fullIndices : Self.smoothIndices(width: x.count, depth: z.count)
        visitSmoothVertices { m.vertices.append($0) }
        return m
    }

    static let smoothWordCount: Int = {
        let side = TerrainGrid.chunkSide + 1
        let pairs = (side * side + 1) / 2
        return 2 * side + 5 * pairs
    }()

    func appendSmooth(to words: inout [UInt32]) -> MeshEntry {
        for i in x.lowerBound...x.upperBound { words.append(grid.point(i, 0, 0).x.bitPattern) }
        for j in z.lowerBound...z.upperBound { words.append(grid.point(0, 0, j).z.bitPattern) }
        var low = Float.infinity, high = -Float.infinity
        var first: Vertex3D?
        func appendPair(_ a: Vertex3D, _ b: Vertex3D) {
            words.append(a.y.bitPattern)
            words.append(a.normal | a.color << 24)
            words.append((a.color >> 8 & 0xFFFF) | b.y.bitPattern << 16)
            words.append(b.y.bitPattern >> 16 | b.normal << 16)
            words.append(b.normal >> 16 | b.color << 8)
        }
        visitSmoothVertices { vertex in
            low = min(low, vertex.y)
            high = max(high, vertex.y)
            if let a = first {
                appendPair(a, vertex)
                first = nil
            } else {
                first = vertex
            }
        }
        if let first { appendPair(first, first) }
        return MeshEntry(lo: grid.point(x.lowerBound, low, z.lowerBound), hi: grid.point(x.upperBound, high, z.upperBound),
                         triangles: x.count * z.count * 2)
    }

    func changedSmoothRows(original: [Float], _ visit: (Range<Int>) -> Void) {
        let columns = grid.width + 1
        let current = grid.samples!.heights
        let side = TerrainGrid.chunkSide + 1
        for j in z.lowerBound...z.upperBound {
            let row = j * columns
            let back = max(0, j - 1) * columns, front = min(grid.depth, j + 1) * columns
            var first = x.upperBound + 1, last = x.lowerBound - 1
            for i in x.lowerBound...x.upperBound {
                let index = row + i, left = row + max(0, i - 1), right = row + min(grid.width, i + 1)
                if current[index] != original[index] || current[left] != original[left] || current[right] != original[right] ||
                    current[back + i] != original[back + i] || current[front + i] != original[front + i] {
                    first = min(first, i)
                    last = i
                }
            }
            if first <= last {
                let start = (j - z.lowerBound) * side + first - x.lowerBound
                visit(start..<(start + 1 + last - first))
            }
        }
    }

    func appendEdit(original: [Float], source: UInt32, packed: [UInt32], offset: Int, to edits: inout [UInt32]) {
        let side = TerrainGrid.chunkSide + 1
        let header = edits.count
        edits.append(source)
        edits.append(contentsOf: repeatElement(0, count: side))
        changedSmoothRows(original: original) { range in
            let x = range.lowerBound % side, z = range.lowerBound / side, end = x + range.count
            edits[header + 1 + z] = UInt32(x | end << 6 | (edits.count - header) << 12)
            let start = offset + 2 * side
            let first = start + range.lowerBound / 2 * 5
            let last = start + ((range.upperBound + 1) / 2) * 5
            edits.append(contentsOf: packed[first..<last])
        }
    }

    private func visitSmoothVertices(_ visit: (Vertex3D) -> Void) {
        for j in z.lowerBound...z.upperBound {
            let dz = grid.cell * (j == 0 || j == grid.depth ? 1 : 2)
            for i in x.lowerBound...x.upperBound {
                let dx = grid.cell * (i == 0 || i == grid.width ? 1 : 2)
                let h = height(i, j)
                let n = simd_normalize(F3((height(i - 1, j) - height(i + 1, j)) / dx, 1,
                                          (height(i, j - 1) - height(i, j + 1)) / dz))
                visit(Vertex3D(grid.point(i, h, j), n, grid.color(h, up: n.y)))
            }
        }
    }

    @inline(__always)
    private func level(_ a: Bool, _ b: Bool, _ diagonal: Bool) -> UInt8 {
        if a && b { return 0 }
        return 3 - (a ? 1 : 0) - (b ? 1 : 0) - (diagonal ? 1 : 0)
    }

    @inline(__always)
    private func wall(_ high: Float, _ low: Float, _ first: Float, _ second: Float) -> UInt8 {
        let top = level(first >= high, false, first > high) | level(second >= high, false, second > high) << 2
        return top | level(second > low, true, second >= low) << 4 | level(first > low, true, first >= low) << 6
    }

    private func columns() -> [Float] {
        var columns = halo
        let last = columns.count - stride
        for i in 0..<stride {
            if z.lowerBound == 0 { columns[i] = -.infinity }
            if z.upperBound == grid.depth { columns[last - stride + i] = -.infinity }
        }
        for row in Swift.stride(from: 0, to: columns.count, by: stride) {
            if x.lowerBound == 0 { columns[row] = -.infinity }
            if x.upperBound == grid.width { columns[row + stride - 2] = -.infinity }
        }
        return columns
    }

    private func blocks() -> MeshData {
        var mesh = MeshData()
        for quad in quads() { quad.append(to: &mesh, grid: grid) }
        return mesh
    }

    private func quads() -> [Quad] {
        var quads: [Quad] = []
        quads.reserveCapacity(256)
        let startX = x.lowerBound, startZ = z.lowerBound
        let heights = columns(), stride = stride, width = x.count, depth = z.count
        var keys = [UInt8](repeating: 0, count: heights.count)
        for j in 0..<depth {
            for i in 0..<width {
                let place = (j + 1) * stride + i + 1, h = heights[place]
                let left = heights[place - 1], right = heights[place + 1]
                let back = heights[place - stride], front = heights[place + stride]
                let backLeft = heights[place - stride - 1], backRight = heights[place - stride + 1]
                let frontLeft = heights[place + stride - 1], frontRight = heights[place + stride + 1]
                let around = SIMD8(left, right, back, front, backLeft, backRight, frontLeft, frontRight)
                if around == SIMD8(repeating: h) {
                    keys[place] = .max
                    continue
                }
                let isLeft = left > h, isRight = right > h, isBack = back > h, isFront = front > h
                keys[place] = level(isLeft, isBack, backLeft > h) | level(isLeft, isFront, frontLeft > h) << 2
                    | level(isRight, isFront, frontRight > h) << 4 | level(isRight, isBack, backRight > h) << 6
                let x0 = startX + i, z0 = startZ + j, x1 = x0 + 1, z1 = z0 + 1
                if left < h, left.isFinite {
                    quads.append(Quad(x0: x0, z0: z1, x1: x0, z1: z0, top: h, bottom: left, face: .left, levels: wall(h, left, frontLeft, backLeft)))
                }
                if right < h, right.isFinite {
                    quads.append(Quad(x0: x1, z0: z0, x1: x1, z1: z1, top: h, bottom: right, face: .right, levels: wall(h, right, backRight, frontRight)))
                }
                if back < h, back.isFinite {
                    quads.append(Quad(x0: x0, z0: z0, x1: x1, z1: z0, top: h, bottom: back, face: .back, levels: wall(h, back, backLeft, backRight)))
                }
                if front < h, front.isFinite {
                    quads.append(Quad(x0: x1, z0: z1, x1: x0, z1: z1, top: h, bottom: front, face: .front, levels: wall(h, front, frontRight, frontLeft)))
                }
            }
        }
        var used = [Bool](repeating: false, count: heights.count)
        for j in 0..<depth {
            for i in 0..<width {
                let place = (j + 1) * stride + i + 1
                if used[place] { continue }
                let h = heights[place], key = keys[place]
                var across = 1, down = 1
                while i + across < width, heights[place + across] == h, keys[place + across] == key, !used[place + across] { across += 1 }
                rows: while j + down < depth {
                    let row = place + down * stride
                    for next in row..<(row + across) where heights[next] != h || keys[next] != key || used[next] { break rows }
                    down += 1
                }
                for row in 0..<down {
                    for next in (place + row * stride)..<(place + row * stride + across) { used[next] = true }
                }
                let x0 = startX + i, z0 = startZ + j
                quads.append(Quad(x0: x0, z0: z0, x1: x0 + across, z1: z0 + down, top: h, bottom: h, face: .top, levels: key))
            }
        }
        return quads
    }
}
