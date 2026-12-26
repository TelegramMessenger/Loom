import CLoomBridge
import Foundation
import LoomBridge
import LoomSIMD

final class RasterAsset3D {
    private let lock = NSLock()
    private var whole: LoomBridgeObject?
    private var pieces: [Range<Int>: LoomBridgeObject] = [:]

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        whole = nil
        pieces.removeAll()
    }

    func get(_ range: Range<Int>? = nil, make: () throws -> LoomBridgeObject) rethrows -> LoomBridgeObject {
        lock.lock()
        defer { lock.unlock() }
        if let range {
            if let found = pieces[range] { return found }
            let made = try make()
            pieces[range] = made
            return made
        }
        if let whole { return whole }
        let made = try make()
        whole = made
        return made
    }

    static func mesh(_ kind: UInt32, _ vertices: [UInt32], _ indices: [UInt32]) throws -> LoomBridgeObject {
        try vertices.withUnsafeBufferPointer { v in
            try indices.withUnsafeBufferPointer { i in
                guard let first = v.baseAddress else { throw LoomBridgeError.refused }
                return try LoomBridgeObject(loom_raster_mesh(kind, first, v.count, i.baseAddress ?? first, i.count))
            }
        }
    }

    static func mesh(_ data: MeshData) throws -> LoomBridgeObject {
        var words: [UInt32] = []
        words.reserveCapacity(data.vertices.count * 5)
        for v in data.vertices {
            words.append(v.x.bitPattern)
            words.append(v.y.bitPattern)
            words.append(v.z.bitPattern)
            words.append(v.normal)
            words.append(v.color)
        }
        return try mesh(0, words, data.indices)
    }

    static func image(_ kind: UInt32, _ width: Int, _ height: Int, _ bytes: UnsafeRawBufferPointer) throws -> LoomBridgeObject {
        guard let p = bytes.bindMemory(to: UInt8.self).baseAddress else { throw LoomBridgeError.refused }
        return try LoomBridgeObject(loom_raster_texture(kind, width, height, p, bytes.count))
    }
}

extension MeshEntry {
    func rasterMesh() throws -> LoomBridgeObject? {
        if let data { return try rasterAsset.get { try RasterAsset3D.mesh(data) } }
        if let page = terrainPage, let words = page.terrainWords, page.terrainBase == nil {
            let start = Int(vertexOffset)
            guard start + TerrainTile.smoothWordCount <= words.count else { return nil }
            return try rasterAsset.get {
                try RasterAsset3D.mesh(2, Array(words[start..<start + TerrainTile.smoothWordCount]), [])
            }
        }
        if packedQuads, let words = terrainWords {
            return try rasterAsset.get { try RasterAsset3D.mesh(3, words, []) }
        }
        return nil
    }
}

extension ModelSubmesh3D {
    func compact(_ range: Range<Int>, _ source: [ModelVertex3D], _ append: (ModelVertex3D) -> Void) -> [UInt32]? {
        guard indices.indices.clamped(to: range) == range else { return nil }
        var slots: [UInt32: UInt32] = [:], local: [UInt32] = []
        local.reserveCapacity(range.count)
        for index in indices[range] {
            if let slot = slots[index] { local.append(slot) }
            else {
                guard source.indices.contains(Int(index)) else { return nil }
                let slot = UInt32(slots.count)
                slots[index] = slot
                local.append(slot)
                append(source[Int(index)])
            }
        }
        return local
    }

    func rasterMesh(_ range: Range<Int>, _ morph: MorphedMesh3D?) throws -> LoomBridgeObject {
        let part = range != indices.indices
        return try (morph?.rasterAsset ?? rasterAsset).get(part ? range : nil) {
            let source = morph?.vertices ?? vertices
            var words: [UInt32] = []
            func append(_ v: ModelVertex3D) {
                words.append(v.px.bitPattern)
                words.append(v.py.bitPattern)
                words.append(v.pz.bitPattern)
                words.append(v.nx.bitPattern)
                words.append(v.ny.bitPattern)
                words.append(v.nz.bitPattern)
                words.append(v.u.bitPattern)
                words.append(v.v.bitPattern)
                words.append(v.w0.bitPattern)
                words.append(v.w1.bitPattern)
                words.append(v.w2.bitPattern)
                words.append(v.w3.bitPattern)
                words.append(UInt32(v.j0) | UInt32(v.j1) << 16)
                words.append(UInt32(v.j2) | UInt32(v.j3) << 16)
                words.append(v.pad0)
                words.append(v.pad1)
            }
            if !part {
                words.reserveCapacity(source.count * 16)
                for vertex in source { append(vertex) }
                return try RasterAsset3D.mesh(1, words, indices)
            }
            guard let local = compact(range, source, append) else { throw LoomBridgeError.refused }
            return try RasterAsset3D.mesh(1, words, local)
        }
    }
}

extension ModelTexture3D {
    func rasterTexture() throws -> LoomBridgeObject? {
        guard width > 0, height > 0, width <= Int.max / 4 / height, pixels.count == width * height * 4 else { return nil }
        return try rasterAsset.get { try pixels.withUnsafeBytes { try RasterAsset3D.image(0, width, height, $0) } }
    }
}

extension SceneSprite3D {
    func rasterTexture() throws -> LoomBridgeObject {
        let page = levels[0]
        return try rasterAsset.get { try page.texels.withUnsafeBytes { try RasterAsset3D.image(1, page.width, page.height, $0) } }
    }
}

extension PanelPicture3D {
    func rasterTexture() throws -> LoomBridgeObject {
        try rasterAsset.get { try texels.withUnsafeBytes { try RasterAsset3D.image(0, width, height, $0) } }
    }
}
