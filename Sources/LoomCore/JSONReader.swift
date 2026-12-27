import CLoomBridge

struct LoomJSONReader {
    private enum Failure: Error { case repeatedKey }

    private struct Layout {
        let shape: LoomShape
        let slots: [Int?]?
    }

    private static let layoutBits = 12
    private static let lastLayout = 1 << layoutBits - 1
    private static let layoutWords = 3

    private var bytes: [UInt8]
    private var words: [UInt64]
    private var next = 1
    private var layouts: [Int: Layout] = [:]
    private let nodes: Int
    private let uniqueKeys: Bool
    private let strict: Bool

    init(_ bytes: [UInt8], nodes: Int, uniqueKeys: Bool = false, strict: Bool = false) {
        self.bytes = bytes
        words = Self.empty(min(bytes.count / 2, 2_048) + 32)
        self.nodes = nodes
        self.uniqueKeys = uniqueKeys
        self.strict = strict
    }

    mutating func read(depth: Int) -> Value? {
        var count = scan(depth: depth)
        while count > words.count {
            words = Self.empty(count)
            count = scan(depth: depth)
        }
        return count > 0 ? try? value() : nil
    }

    private static func empty(_ count: Int) -> [UInt64] { [UInt64](repeating: 0, count: count) }

    private mutating func scan(depth: Int) -> Int {
        loom_wire_bytes_json(&bytes, bytes.count, nodes, depth, strict, &words, words.count)
    }

    private mutating func word() -> UInt64 {
        next += 1
        return words[next - 1]
    }

    private func text(at index: Int) -> String {
        let start = Int(words[index + 1])
        return String(decoding: bytes[start..<start + Int(words[index] >> 4)], as: UTF8.self)
    }

    private mutating func value() throws -> Value {
        let word = word()
        let rest = Int(word >> 4)
        switch UInt32(word & 15) {
        case LOOM_WIRE_BYTES_JSON_NULL: return .null
        case LOOM_WIRE_BYTES_JSON_FALSE: return .bool(false)
        case LOOM_WIRE_BYTES_JSON_TRUE: return .bool(true)
        case LOOM_WIRE_BYTES_JSON_INT: return .int(Int(Int64(bitPattern: word) >> 4))
        case LOOM_WIRE_BYTES_JSON_LONG_INT: return .int(Int(Int64(bitPattern: self.word())))
        case LOOM_WIRE_BYTES_JSON_DOUBLE: return .double(Double(bitPattern: self.word()))
        case LOOM_WIRE_BYTES_JSON_STRING:
            next += 1
            return .string(text(at: next - 2))
        case LOOM_WIRE_BYTES_JSON_LIST: return .list(try list(rest))
        default: return .record(try record(layout(rest & Self.lastLayout), others: rest >> Self.layoutBits))
        }
    }

    private mutating func list(_ count: Int) throws -> [Value] {
        var values: [Value] = []
        values.reserveCapacity(count)
        for _ in 0..<count { values.append(try value()) }
        return values
    }

    private mutating func record(_ layout: Layout, others: Int) throws -> LoomRecord {
        var values = try layout.slots == nil ? list(layout.shape.count) : [Value](repeating: .null, count: layout.shape.count)
        for slot in layout.slots ?? [] {
            let value = try value()
            if let slot { values[slot] = value } else if uniqueKeys { throw Failure.repeatedKey }
        }
        guard others > 0 else { return LoomRecord(shape: layout.shape, values: values) }
        var fields = Dictionary(uniqueKeysWithValues: zip(layout.shape.keys, values))
        for _ in 0..<others {
            next += 2
            let name = text(at: next - 2)
            let value = try value()
            if fields[name] == nil { fields[name] = value } else if uniqueKeys { throw Failure.repeatedKey }
        }
        return LoomRecord(fields)
    }

    private mutating func layout(_ index: Int) -> Layout {
        if let layout = layouts[index] { return layout }
        func place(_ index: Int) -> Int { Int(words[0]) + (index - 1) * Self.layoutWords }
        let width = index > 0 ? Int(words[place(index)] >> Self.layoutBits) : 0
        var names = [String](repeating: "", count: width)
        var longest = index
        for key in names.indices.reversed() {
            names[key] = text(at: place(longest) + 1)
            longest = Int(words[place(longest)]) & Self.lastLayout
        }
        var seen: Set<String> = [], taken: Set<Int> = []
        let shape = LoomShape.of(names.allSatisfy { $0.utf8.allSatisfy { $0 < 128 } } ? names : names.filter { seen.insert($0).inserted })
        let slots = names == shape.keys ? nil : names.map { shape.index(of: $0).flatMap { taken.insert($0).inserted ? $0 : nil } }
        let layout = Layout(shape: shape, slots: slots)
        layouts[index] = layout
        return layout
    }
}
