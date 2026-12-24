enum LoomSortKeys {
    @inline(__always)
    static func order(of keys: [Value]) -> [Int]? { keys.count < 32 ? nil : quickOrder(keys) }

    private static func quickOrder(_ keys: [Value]) -> [Int]? {
        switch keys[0] {
        case .double: return numbers(keys)
        case .int:
            if isFraction(keys[keys.count / 2]) || isFraction(keys[keys.count - 1]) { return numbers(keys) }
            return keys.count < 64 ? nil : plain(keys)
        case let .string(first):
            if isForeign(first) { return texts(keys) ?? plain(keys) }
            guard keys.count >= 64 else { return nil }
            return isForeign(keys[keys.count / 2]) || isForeign(keys[keys.count - 1]) ? texts(keys) ?? plain(keys) : plain(keys)
        default: return nil
        }
    }

    static func rows(_ rows: [Value], in order: [Int]) -> [Value] {
        for place in order.indices where order[place] != place { return order.map { rows[$0] } }
        return order.count == rows.count ? rows : order.map { rows[$0] }
    }

    private static func plain(_ keys: [Value]) -> [Int]? {
        if case .int = keys[0] {
            for key in keys { guard case .int = key else { return nil } }
        } else {
            for key in keys { guard case .string = key else { return nil } }
        }
        return keys.indices.sorted { VM.comesBefore(keys[$0], keys[$1]) }
    }

    private static func isFraction(_ key: Value) -> Bool {
        if case .double = key { return true }
        return false
    }

    private static func isForeign(_ key: Value) -> Bool {
        if case let .string(text) = key { return isForeign(text) }
        return false
    }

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
