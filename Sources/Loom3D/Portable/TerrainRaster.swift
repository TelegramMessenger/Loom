import LoomSIMD

extension MeshEntry {
    var rasterData: MeshData? {
        if let data { return data }
        if let page = terrainPage, let words = page.terrainWords, page.terrainBase == nil {
            data = Self.smoothTile(words, at: Int(vertexOffset))
        } else if packedQuads, let words = terrainWords {
            data = Self.blockTile(words)
        }
        return data
    }

    static func unpackedNormal(_ packed: UInt32) -> F3 {
        func axis(_ shift: UInt32) -> Float { Float(Int8(truncatingIfNeeded: packed >> shift)) / 127 }
        return F3(axis(0), axis(8), axis(16))
    }

    private static func smoothTile(_ words: [UInt32], at start: Int) -> MeshData? {
        let side = TerrainGrid.chunkSide + 1, heights = start + 2 * side
        guard start >= 0, start + TerrainTile.smoothWordCount <= words.count else { return nil }
        var mesh = MeshData()
        mesh.vertices.reserveCapacity(side * side)
        for i in 0..<side * side {
            let pair = heights + i / 2 * 5, height: UInt32, normal: UInt32, color: UInt32
            if i % 2 == 0 {
                height = words[pair]
                normal = words[pair + 1] & 0xFF_FFFF
                color = words[pair + 1] >> 24 | (words[pair + 2] & 0xFFFF) << 8
            } else {
                height = words[pair + 2] >> 16 | words[pair + 3] << 16
                normal = words[pair + 3] >> 16 | (words[pair + 4] & 0xFF) << 16
                color = words[pair + 4] >> 8
            }
            let place = F3(Float(bitPattern: words[start + i % side]), Float(bitPattern: height), Float(bitPattern: words[start + side + i / side]))
            mesh.vertices.append(Vertex3D(place, unpackedNormal(normal), color | 0xFF00_0000))
        }
        mesh.indices = TerrainTile.fullIndices
        mesh.computeBounds()
        return mesh
    }

    private static func blockTile(_ words: [UInt32]) -> MeshData? {
        let side = TerrainGrid.chunkSide + 1, quads = 2 * side + 2
        guard quads <= words.count else { return nil }
        let shades = words[2 * side], palette = Int(words[2 * side + 1])
        guard palette >= quads, palette <= words.count else { return nil }
        let normals = [F3(0, 1, 0), F3(1, 0, 0), F3(-1, 0, 0), F3(0, 0, 1), F3(0, 0, -1)]
        var mesh = MeshData()
        for at in stride(from: quads, to: palette - 1, by: 2) {
            let coords = words[at], levels = words[at + 1], face = Int(coords >> 24)
            let top = palette + 3 * Int(levels & 2047), bottom = palette + 3 * Int(levels >> 11 & 2047)
            guard face < normals.count, top + 2 < words.count, bottom < words.count else { return nil }
            let color = words[top + (face == 0 ? 1 : 2)] & 0xFF_FFFF
            func corner(_ i: UInt32) -> F3 {
                let far = i >= 2, side3 = i == 1 || i == 2
                let x = Int(coords >> ((face == 0 ? far : side3) ? 12 : 0) & 63), z = Int(coords >> (side3 ? 18 : 6) & 63)
                return F3(Float(bitPattern: words[min(x, side - 1)]), Float(bitPattern: words[far ? bottom : top]), Float(bitPattern: words[side + min(z, side - 1)]))
            }
            func paint(_ i: UInt32) -> UInt32 { color | (shades >> ((levels >> (24 + i * 2) & 3) * 8) & 255) << 24 }
            mesh.quad(corner(0), corner(1), corner(2), corner(3), normals[face], (paint(0), paint(1), paint(2), paint(3)))
        }
        mesh.computeBounds()
        return mesh
    }
}
