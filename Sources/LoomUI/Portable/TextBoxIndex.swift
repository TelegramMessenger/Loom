struct TextBoxIndex {
    private var first: [Int: Int32] = [:]
    private var next: [Int32: Int32] = [:]

    func find(_ hash: Int, matching: (Int) -> Bool) -> Int32? {
        var slot = first[hash]
        while let i = slot {
            if matching(Int(i)) { return i }
            slot = next[i]
        }
        return nil
    }

    mutating func insert(_ i: Int32, hash: Int) {
        if let previous = first.updateValue(i, forKey: hash) { next[i] = previous }
    }

    mutating func remove(_ i: Int32, hash: Int) {
        guard var slot = first[hash] else { return }
        if slot == i {
            first[hash] = next.isEmpty ? nil : next.removeValue(forKey: i)
            return
        }
        while let following = next[slot] {
            if following == i {
                let successor = next.removeValue(forKey: i)
                next[slot] = successor
                return
            }
            slot = following
        }
    }
}
