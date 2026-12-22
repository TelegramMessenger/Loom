/// Rows by key for list reconciliation, each key's rows served first come, first served.
/// An open-addressing table with a seeded multiply mix: integer, double, bool and null keys
/// skip SipHash; strings and other keys mix in their own hash, so equal values always meet.
struct RowKeyQueues<Payload> {
    private struct Bucket {
        var entry: Int32 = -1
        var head: Int32 = -1
        var tail: Int32 = -1
    }
    private var buckets: [Bucket]
    private var hashes: [UInt64] = []
    private var keys: [Value] = []
    private(set) var payloads: [Payload] = []
    private var next: [Int32] = []
    private var taken: [Bool] = []
    private var mask: Int

    init(capacity: Int) {
        var size = 8
        while size < capacity * 2 { size <<= 1 }
        buckets = [Bucket](repeating: Bucket(), count: size)
        mask = size - 1
        hashes.reserveCapacity(capacity)
        keys.reserveCapacity(capacity)
        payloads.reserveCapacity(capacity)
        next.reserveCapacity(capacity)
        taken.reserveCapacity(capacity)
    }

    var isEmpty: Bool { keys.isEmpty }

    mutating func append(_ key: Value, _ payload: Payload) {
        if (keys.count + 1) * 2 > buckets.count { grow() }
        let e = Int32(keys.count)
        let h = RowKeyQueues.hash(key)
        hashes.append(h)
        keys.append(key)
        payloads.append(payload)
        next.append(-1)
        taken.append(false)
        var i = Int(truncatingIfNeeded: h) & mask
        while true {
            let k = buckets[i].entry
            if k < 0 {
                buckets[i].entry = e
                buckets[i].head = e
                buckets[i].tail = e
                return
            }
            if hashes[Int(k)] == h && keys[Int(k)] == key {
                let tail = buckets[i].tail
                if buckets[i].head < 0 { buckets[i].head = e } else { next[Int(tail)] = e }
                buckets[i].tail = e
                return
            }
            i = (i + 1) & mask
        }
    }

    /// The first row not yet taken for `key`, as an index into `payloads`.
    mutating func popFirst(_ key: Value) -> Int? {
        let h = RowKeyQueues.hash(key)
        var i = Int(truncatingIfNeeded: h) & mask
        while true {
            let k = buckets[i].entry
            if k < 0 { return nil }
            if hashes[Int(k)] == h && keys[Int(k)] == key {
                let e = buckets[i].head
                guard e >= 0 else { return nil }
                buckets[i].head = next[Int(e)]
                taken[Int(e)] = true
                return Int(e)
            }
            i = (i + 1) & mask
        }
    }

    /// Rows never taken, in the order they were added.
    func forEachRemaining(_ visit: (Payload) -> Void) {
        for e in taken.indices where !taken[e] { visit(payloads[e]) }
    }

    private mutating func grow() {
        let size = buckets.count * 2
        buckets = [Bucket](repeating: Bucket(), count: size)
        mask = size - 1
        for e in keys.indices {
            var i = Int(truncatingIfNeeded: hashes[e]) & mask
            while true {
                let k = buckets[i].entry
                if k < 0 {
                    buckets[i].entry = Int32(e)
                    if !taken[e] { buckets[i].head = Int32(e) }
                    buckets[i].tail = Int32(e)
                    break
                }
                if hashes[Int(k)] == hashes[e] && keys[Int(k)] == keys[e] {
                    if !taken[e] {
                        if buckets[i].head < 0 { buckets[i].head = Int32(e) }
                    }
                    buckets[i].tail = Int32(e)
                    break
                }
                i = (i + 1) & mask
            }
        }
    }

    @inline(__always)
    static func hash(_ key: Value) -> UInt64 {
        var x: UInt64
        switch key {
        case .null: x = 0x6a09_e667_f3bc_c908
        case let .bool(b): x = b ? 0xbb67_ae85_84ca_a73b : 0x3c6e_f372_fe94_f82b
        case let .int(i): x = UInt64(UInt(bitPattern: i))
        case let .double(d): x = (d == 0 ? 0 : d.bitPattern) ^ 0xa54f_f53a_5f1d_36f1
        default: x = UInt64(UInt(bitPattern: key.hashValue))
        }
        x ^= RowKeySeed.value
        x ^= x >> 33
        x &*= 0xff51_afd7_ed55_8ccd
        x ^= x >> 33
        x &*= 0xc4ce_b9fe_1a85_ec53
        x ^= x >> 33
        return x
    }
}

enum RowKeySeed {
    static let value = UInt64.random(in: 0 ... .max)
}
