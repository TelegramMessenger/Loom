struct GLTFMeshoptIndices {
    private let bytes: [UInt8]
    private let end: Int
    private var position = 1
    private var next: UInt32 = 0
    private var last: UInt32 = 0
    private var edges = [SIMD2<UInt32>](repeating: SIMD2(), count: 16)
    private var edgeCount = 0
    private var vertices = [UInt32](repeating: 0, count: 16)
    private var vertexCount = 0

    init?(_ bytes: [UInt8], header: UInt8, tail: Int) {
        guard bytes.first == header, bytes.count > tail else { return nil }
        self.bytes = bytes
        end = bytes.count - tail
    }

    mutating func sequence(_ count: Int) -> [UInt32]? {
        var out = [UInt32](repeating: 0, count: count)
        var bases = SIMD2<UInt32>()
        for i in 0..<count {
            guard let value = number() else { return nil }
            let base = Int(value & 1)
            bases[base] &+= Self.signed(value &>> 1)
            out[i] = bases[base]
        }
        return position == end ? out : nil
    }

    mutating func triangles(_ count: Int) -> [UInt32]? {
        let table = Array(bytes[end...])
        guard table[14] == 0, table[15] == 0, table.allSatisfy({ $0 &>> 4 != 15 && $0 & 15 != 15 }) else { return nil }
        var out = [UInt32](repeating: 0, count: count * 3)
        position = 1 + count
        guard position <= end else { return nil }
        for i in 0..<count {
            let code = bytes[1 + i]
            guard let (a, b, c) = code < 0xF0 ? neighbor(code) : separate(code, table) else { return nil }
            out[i * 3] = a
            out[i * 3 + 1] = b
            out[i * 3 + 2] = c
        }
        return position == end ? out : nil
    }

    @inline(__always)
    private mutating func neighbor(_ code: UInt8) -> (UInt32, UInt32, UInt32)? {
        let back = Int(code &>> 4)
        guard back < edgeCount else { return nil }
        let edge = edges[(edgeCount &- 1 &- back) & 15]
        let c: UInt32
        switch code & 15 {
        case 0:
            c = fresh()
            push(c)
        case 13:
            last &-= 1
            c = last
            push(c)
        case 14:
            last &+= 1
            c = last
            push(c)
        case 15:
            guard let index = explicit() else { return nil }
            c = index
            push(c)
        default:
            guard let index = recent(code & 15) else { return nil }
            c = index
        }
        push(c, edge.y)
        push(edge.x, c)
        return (edge.x, edge.y, c)
    }

    private mutating func separate(_ code: UInt8, _ table: [UInt8]) -> (UInt32, UInt32, UInt32)? {
        let pair: UInt8
        if code < 0xFE {
            pair = table[Int(code & 15)]
        } else {
            guard position < end else { return nil }
            pair = bytes[position]
            position += 1
            if pair == 0 { next = 0 }
        }
        guard let a = code == 0xFF ? explicit() : fresh(),
              let b = corner(pair &>> 4), let c = corner(pair & 15) else { return nil }
        push(b, a)
        push(c, b)
        push(a, c)
        push(a)
        if pair &>> 4 == 0 || pair &>> 4 == 15 { push(b) }
        if pair & 15 == 0 || pair & 15 == 15 { push(c) }
        return (a, b, c)
    }

    private mutating func corner(_ kind: UInt8) -> UInt32? {
        switch kind {
        case 0: return fresh()
        case 15: return explicit()
        default: return recent(kind - 1)
        }
    }

    private mutating func fresh() -> UInt32 {
        defer { next &+= 1 }
        return next
    }

    private func recent(_ back: UInt8) -> UInt32? {
        Int(back) < vertexCount ? vertices[(vertexCount &- 1 &- Int(back)) & 15] : nil
    }

    private mutating func push(_ vertex: UInt32) {
        vertices[vertexCount & 15] = vertex
        vertexCount += 1
    }

    private mutating func push(_ from: UInt32, _ to: UInt32) {
        edges[edgeCount & 15] = SIMD2(from, to)
        edgeCount += 1
    }

    private mutating func explicit() -> UInt32? {
        guard let value = number() else { return nil }
        last &+= Self.signed(value)
        return last
    }

    private static func signed(_ value: UInt32) -> UInt32 {
        value &>> 1 ^ (0 &- (value & 1))
    }

    @inline(__always)
    private mutating func number() -> UInt32? {
        if position < end, bytes[position] < 0x80 {
            position += 1
            return UInt32(bytes[position - 1])
        }
        return longNumber()
    }

    private mutating func longNumber() -> UInt32? {
        var value: UInt32 = 0
        for shift in stride(from: UInt32(0), to: 35, by: 7) {
            guard position < end else { return nil }
            let byte = bytes[position]
            position += 1
            value |= UInt32(byte & 0x7F) &<< shift
            if byte < 0x80 { return value }
        }
        return nil
    }
}
