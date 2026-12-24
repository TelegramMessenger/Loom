struct SpellingFlagSets: Sendable {
    enum Kind { case byte, long, number, letter }

    static let hidden: UInt16 = .max
    static let none: UInt32 = 0
    private static let zero: UInt16 = .max - 1
    private static let largest = 65_500

    var kind = Kind.byte
    private var store: [UInt16] = []
    private var ends: [UInt32] = [0]
    private var known: [ArraySlice<UInt8>: UInt32] = [:]
    private var made: [[UInt16]: UInt32] = [[]: 0]
    private var aliases: [UInt32] = []

    var usesAliases: Bool { !aliases.isEmpty }

    func contains(_ set: UInt32, _ flag: UInt16) -> Bool {
        guard set != Self.none, flag != 0 else { return false }
        var start = Int(ends[Int(set) - 1]), end = Int(ends[Int(set)])
        while start < end {
            let middle = (start + end) / 2
            if store[middle] == flag { return true }
            if store[middle] < flag { start = middle + 1 } else { end = middle }
        }
        return false
    }

    func flags(_ set: UInt32) -> ArraySlice<UInt16> {
        set == Self.none ? [] : store[Int(ends[Int(set) - 1]) ..< Int(ends[Int(set)])]
    }

    func parse(_ bytes: ArraySlice<UInt8>) -> [UInt16] {
        switch kind {
        case .byte: return bytes.map(UInt16.init)
        case .letter: return SpellingEncoding.utf8.letters(bytes)
        case .long:
            return stride(from: bytes.startIndex, to: bytes.endIndex - 1, by: 2).map { UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]) }
        case .number:
            return bytes.split(separator: 0x2C).compactMap { Self.number($0).flatMap { $0 > Self.largest ? nil : $0 == 0 ? Self.zero : UInt16($0) } }
        }
    }

    func flag(_ bytes: ArraySlice<UInt8>) -> UInt16 { parse(bytes).first ?? 0 }

    static func number(_ bytes: ArraySlice<UInt8>) -> Int? {
        var value = 0, seen = false
        for byte in bytes {
            guard byte >= 0x30, byte <= 0x39 else { break }
            value = value * 10 + Int(byte - 0x30)
            seen = true
            if value > 100_000_000 { return nil }
        }
        return seen ? value : nil
    }

    mutating func addAlias(_ bytes: ArraySlice<UInt8>) { aliases.append(insert(parse(bytes))) }

    mutating func set(_ bytes: ArraySlice<UInt8>) -> UInt32 {
        if bytes.isEmpty { return Self.none }
        if let found = known[bytes] { return found }
        let result: UInt32
        if usesAliases, let number = Self.number(bytes), bytes.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) {
            result = number > 0 && number <= aliases.count ? aliases[number - 1] : Self.none
        } else {
            result = insert(parse(bytes))
        }
        known[bytes] = result
        return result
    }

    mutating func adding(_ flag: UInt16, to set: UInt32) -> UInt32 { insert(Array(flags(set)) + [flag]) }

    mutating func insert(_ flags: [UInt16]) -> UInt32 {
        let flags = Set(flags).subtracting([0]).sorted()
        if let found = made[flags] { return found }
        store += flags
        ends.append(UInt32(store.count))
        let id = UInt32(ends.count - 1)
        made[flags] = id
        return id
    }

    mutating func finish() { (known, made) = ([:], [:]) }
}
