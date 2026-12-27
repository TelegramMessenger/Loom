import LoomSIMD

extension MeshData {
    static func bridgeMesh(_ words: ArraySlice<UInt32>?) -> MeshData {
        guard let words, let start = words.indices.first, words.count >= 8,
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
        let corners = (0 ..< vertices).map { Vertex3D(at: vector(first + $0 * 5), normal: words[first + $0 * 5 + 3], color: words[first + $0 * 5 + 4]) }
        guard words[end...].allSatisfy({ $0 < words[start] }) else { return MeshData() }
        return MeshData(vertices: corners, indices: Array(words[end...]), lo: lo, hi: hi)
    }
}
