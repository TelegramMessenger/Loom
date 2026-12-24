struct SpellingWords: Sendable {
    private static let homonyms = 64

    private var letters: [UInt16] = []
    private var ends: [UInt32] = [0]
    private var sets: [UInt32] = []
    private var table: [UInt32] = []

    var count: Int { sets.count }

    subscript(word: Int) -> ArraySlice<UInt16> { letters[Int(ends[word]) ..< Int(ends[word + 1])] }

    func flags(_ word: Int) -> UInt32 { sets[word] }

    mutating func append(_ word: some Collection<UInt16>, _ flags: UInt32) {
        letters.append(contentsOf: word)
        ends.append(UInt32(letters.count))
        sets.append(flags)
    }

    mutating func index() {
        var size = 16
        while size < sets.count * 3 / 2 { size *= 2 }
        table = Array(repeating: 0, count: size)
        for word in sets.indices {
            let value = self[word]
            var slot = Self.hash([], value, []) & (size - 1), same = 0
            while table[slot] != 0 {
                if self[Int(table[slot]) - 1] == value { same += 1 }
                if same >= Self.homonyms { break }
                slot = (slot + 1) & (size - 1)
            }
            if same < Self.homonyms { table[slot] = UInt32(word + 1) }
        }
    }

    private static func hash(_ head: [UInt16], _ middle: ArraySlice<UInt16>, _ tail: [UInt16]) -> Int {
        var value: UInt64 = 0xCBF2_9CE4_8422_2325
        for letter in head { value = (value ^ UInt64(letter)) &* 0x100_0000_01B3 }
        for letter in middle { value = (value ^ UInt64(letter)) &* 0x100_0000_01B3 }
        for letter in tail { value = (value ^ UInt64(letter)) &* 0x100_0000_01B3 }
        return Int(truncatingIfNeeded: (value ^ value >> 32) & 0x7FFF_FFFF)
    }

    private func matches(_ word: Int, _ head: [UInt16], _ middle: ArraySlice<UInt16>, _ tail: [UInt16]) -> Bool {
        let start = Int(ends[word]), end = Int(ends[word + 1])
        guard end - start == head.count + middle.count + tail.count else { return false }
        var at = start
        for letter in head {
            guard letters[at] == letter else { return false }
            at += 1
        }
        for letter in middle {
            guard letters[at] == letter else { return false }
            at += 1
        }
        for letter in tail {
            guard letters[at] == letter else { return false }
            at += 1
        }
        return true
    }

    func each(_ head: [UInt16] = [], _ middle: ArraySlice<UInt16>, _ tail: [UInt16] = [], _ found: (Int) -> Bool) -> Bool {
        guard !table.isEmpty else { return false }
        var slot = Self.hash(head, middle, tail) & (table.count - 1)
        while table[slot] != 0 {
            let word = Int(table[slot]) - 1
            if matches(word, head, middle, tail), found(word) { return true }
            slot = (slot + 1) & (table.count - 1)
        }
        return false
    }

    func contains(_ word: [UInt16]) -> Bool { each([], word[...]) { _ in true } }
}
