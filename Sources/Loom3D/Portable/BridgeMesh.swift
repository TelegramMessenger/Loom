import LoomSIMD

extension MeshData {
    static func bridgeMesh(_ words: [UInt32]?) -> MeshData {
        guard let words else { return MeshData() }
        return bridgeMesh(words[...])
    }

    static func bridgeMesh(_ words: ArraySlice<UInt32>) -> MeshData {
        let start = words.startIndex
        guard words.count >= 8,
              let vertices = Int(exactly: words[start]), let indices = Int(exactly: words[start + 1]),
              vertices <= (words.count - 8) / 5, words.count - 8 - vertices * 5 == indices,
              indices % 3 == 0 else { return MeshData() }
        let first = start + 8, end = first + vertices * 5
        func vector(_ offset: Int) -> F3 {
            F3(Float(bitPattern: words[offset]), Float(bitPattern: words[offset + 1]), Float(bitPattern: words[offset + 2]))
        }
        let lo = vector(start + 2), hi = vector(start + 5)
        let finite = F3(repeating: .greatestFiniteMagnitude)
        guard all(simd_abs(lo) .<= finite), all(simd_abs(hi) .<= finite), all(lo .<= hi) else { return MeshData() }
        var mesh = MeshData()
        mesh.lo = lo
        mesh.hi = hi
        mesh.vertices.reserveCapacity(vertices)
        for i in stride(from: first, to: end, by: 5) {
            mesh.vertices.append(Vertex3D(at: vector(i), normal: words[i + 3], color: words[i + 4]))
        }
        guard words[end...].allSatisfy({ $0 < words[start] }) else { return MeshData() }
        mesh.indices = Array(words[end...])
        return mesh
    }
}
