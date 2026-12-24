struct SpellingCondition: Sendable, Hashable {
    private enum Unit: Sendable, Hashable {
        case any
        case one(UInt16)
        case set([UInt16], excluded: Bool)
    }

    private var units: [Unit] = []

    var count: Int { units.count }

    init(_ pattern: [UInt16]) {
        var at = 0
        while at < pattern.count {
            let letter = pattern[at]
            at += 1
            switch letter {
            case 0x2E: units.append(.any)
            case 0x5B:
                let end = pattern[at...].firstIndex(of: 0x5D) ?? pattern.count
                var letters = Array(pattern[at ..< end])
                let excluded = letters.first == 0x5E
                if excluded { letters.removeFirst() }
                units.append(.set(letters, excluded: excluded))
                at = min(end + 1, pattern.count)
            default: units.append(.one(letter))
            }
        }
        if units == [.any] { units = [] }
    }

    private func matches(_ unit: Unit, _ letter: UInt16) -> Bool {
        switch unit {
        case .any: return true
        case let .one(wanted): return wanted == letter
        case let .set(letters, excluded): return letters.contains(letter) != excluded
        }
    }

    func holds(atEndOf word: ArraySlice<UInt16>, _ tail: [UInt16]) -> Bool {
        guard units.count <= word.count + tail.count else { return false }
        for (offset, unit) in units.reversed().enumerated() {
            let letter = offset < tail.count ? tail[tail.count - 1 - offset] : word[word.endIndex - 1 - (offset - tail.count)]
            guard matches(unit, letter) else { return false }
        }
        return true
    }

    func holds(atStartOf word: [UInt16]) -> Bool {
        guard units.count <= word.count else { return false }
        for (offset, unit) in units.enumerated() where !matches(unit, word[offset]) { return false }
        return true
    }
}

struct SpellingAffix: Sendable {
    let flag: UInt16
    let crosses: Bool
    let strip: [UInt16]
    let add: [UInt16]
    let next: UInt32
    let condition: SpellingCondition
}

struct SpellingAffixTree: Sendable {
    struct Group: Sendable {
        let strip: [UInt16]
        let affixes: [Int]
        let following: [Int]
        let leading: [Int]
    }

    static let longest = 64

    private(set) var affixes: [SpellingAffix] = []
    private var children: [UInt64: Int] = [:]
    private var groups: [[Group]] = [[]]
    private(set) var byFlag: [UInt16: [Int]] = [:]
    let atEnd: Bool

    init(atEnd: Bool) { self.atEnd = atEnd }

    mutating func append(_ affix: SpellingAffix) { affixes.append(affix) }

    mutating func build(continued: Set<UInt16>) {
        var gathered: [[[UInt16]: [Int]]] = [[:]]
        for (index, affix) in affixes.enumerated() {
            byFlag[affix.flag, default: []].append(index)
            var node = 0
            for letter in atEnd ? affix.add.reversed() : affix.add {
                let key = UInt64(node) << 16 | UInt64(letter)
                if let next = children[key] {
                    node = next
                } else {
                    gathered.append([:])
                    node = gathered.count - 1
                    children[key] = node
                }
            }
            gathered[node][affix.strip, default: []].append(index)
        }
        groups = gathered.map { node in
            node.map { strip, members in
                Group(strip: strip, affixes: members, following: members.filter { continued.contains(affixes[$0].flag) }, leading: members.filter { affixes[$0].next != SpellingFlagSets.none })
            }.sorted { $0.affixes[0] < $1.affixes[0] }
        }
    }

    func each(_ word: ArraySlice<UInt16>, _ found: (_ length: Int, Group) -> Bool) -> Bool {
        guard !affixes.isEmpty else { return false }
        var node = 0, length = 0
        while true {
            for group in groups[node] where found(length, group) { return true }
            guard length < word.count else { return false }
            let letter = atEnd ? word[word.endIndex - 1 - length] : word[word.startIndex + length]
            guard let next = children[UInt64(node) << 16 | UInt64(letter)] else { return false }
            node = next
            length += 1
        }
    }
}
