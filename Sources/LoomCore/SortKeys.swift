enum LoomSortKeys {
    @inline(__always)
    static func order(of keys: [Value]) -> [Int]? {
        guard keys.count >= 32, keys.count <= VM.collectionLimit else { return nil }
        switch keys[0] {
        case .double: return numbers(keys)
        case let .string(first): return keys.count >= 64 || isForeign(first) ? names(keys) : nil
        case .int: return keys.count >= 64 ? integers(keys) : nil
        default: return nil
        }
    }

    private static func integers(_ keys: [Value]) -> [Int]? {
        isFraction(keys[keys.count / 2]) || isFraction(keys[keys.count - 1]) ? numbers(keys) : nil
    }

    private static func names(_ keys: [Value]) -> [Int]? {
        isForeign(keys[0]) || isForeign(keys[keys.count / 2]) || isForeign(keys[keys.count - 1]) ? texts(keys) : nil
    }

    private static func isFraction(_ key: Value) -> Bool {
        if case .double = key { return true }
        return false
    }

    private static func isForeign(_ key: Value) -> Bool {
        if case let .string(text) = key { return isForeign(text) }
        return false
    }

    @inline(__always)
    private static func isForeign(_ text: String) -> Bool { text.utf8.first.map { $0 >= 0x80 } ?? false }

    private static func numbers(_ keys: [Value]) -> [Int]? {
        var ranks: [(key: Double, place: Int)] = []
        ranks.reserveCapacity(keys.count)
        for key in keys {
            switch key {
            case let .int(number) where number.magnitude <= 1 << 53: ranks.append((Double(number), ranks.count))
            case let .double(number) where !number.isNaN: ranks.append((number, ranks.count))
            default: return nil
            }
        }
        ranks.sort { $0.key != $1.key ? $0.key < $1.key : $0.place < $1.place }
        return ranks.map(\.place)
    }

    private static func texts(_ keys: [Value]) -> [Int]? {
        let limit = min(64 * keys.count, 4 << 20)
        var bytes: [UInt8] = []
        var starts = [0]
        var ranks: [(prefix: UInt64, place: Int)] = []
        starts.reserveCapacity(keys.count + 1)
        ranks.reserveCapacity(keys.count)
        for key in keys {
            let start = bytes.count
            guard case let .string(text) = key, text.utf8.count <= limit - start else { return nil }
            bytes += text.utf8
            guard isComposed(bytes[start...]) else { return nil }
            var prefix: UInt64 = 0
            for place in start..<start + 8 { prefix = prefix << 8 | (place < bytes.count ? UInt64(bytes[place]) : 0) }
            ranks.append((prefix, ranks.count))
            starts.append(bytes.count)
        }
        ranks.sort { a, b in
            if a.prefix != b.prefix { return a.prefix < b.prefix }
            let left = starts[a.place]..<starts[a.place + 1], right = starts[b.place]..<starts[b.place + 1]
            var step = 8
            while step < left.count, step < right.count {
                let one = bytes[left.lowerBound + step], other = bytes[right.lowerBound + step]
                if one != other { return one < other }
                step += 1
            }
            return left.count != right.count ? left.count < right.count : a.place < b.place
        }
        return ranks.map(\.place)
    }

    private static func isComposed(_ bytes: ArraySlice<UInt8>) -> Bool {
        var place = bytes.startIndex
        while place < bytes.endIndex {
            let next = place + 1 < bytes.endIndex ? bytes[place + 1] : 0
            switch bytes[place] {
            case 0..<0x80: place += 1
            case 0xc2...0xca, 0xd0, 0xd1, 0xd3: place += 2
            case 0xe2 where next == 0x80 && bytes[place + 2] >= 0x82: place += 3
            case 0xe4...0xe9: place += 3
            case 0xef where next == 0xb8 && bytes[place + 2] == 0x8f: place += 3
            case 0xf0 where next == 0x9f: place += 4
            default: return false
            }
        }
        return true
    }
}
