package enum LoomWireSHA256 {
    package static let digestLength = 32
    package static let blockLength = 64

    private static let initialState: [UInt32] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ]

    private static let roundConstants: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]

    package struct Hasher {
        private var state: [UInt32] = LoomWireSHA256.initialState
        private var buffer: [UInt8] = []
        private var byteCount: UInt64 = 0

        package init() {
            buffer.reserveCapacity(LoomWireSHA256.blockLength)
        }

        package mutating func update<C: Collection>(_ bytes: C) where C.Element == UInt8 {
            guard !bytes.isEmpty else { return }
            byteCount &+= UInt64(bytes.count)
            var cursor = bytes.startIndex
            let end = bytes.endIndex
            if !buffer.isEmpty {
                while buffer.count < LoomWireSHA256.blockLength, cursor < end {
                    buffer.append(bytes[cursor])
                    bytes.formIndex(after: &cursor)
                }
                if buffer.count == LoomWireSHA256.blockLength {
                    var schedule = [UInt32](repeating: 0, count: 64)
                    LoomWireSHA256.compress(buffer, at: buffer.startIndex, state: &state, schedule: &schedule)
                    buffer.removeAll(keepingCapacity: true)
                }
            }
            var schedule = [UInt32](repeating: 0, count: 64)
            var remaining = bytes.distance(from: cursor, to: end)
            while remaining >= LoomWireSHA256.blockLength {
                LoomWireSHA256.compress(bytes, at: cursor, state: &state, schedule: &schedule)
                bytes.formIndex(&cursor, offsetBy: LoomWireSHA256.blockLength)
                remaining -= LoomWireSHA256.blockLength
            }
            while cursor < end {
                buffer.append(bytes[cursor])
                bytes.formIndex(after: &cursor)
            }
        }

        package func finalize() -> [UInt8] {
            var finalState = state
            var padded = buffer
            padded.append(0x80)
            while padded.count % LoomWireSHA256.blockLength != 56 { padded.append(0) }
            let bitLength = byteCount &* 8
            for shift in stride(from: 56, through: 0, by: -8) {
                padded.append(UInt8(truncatingIfNeeded: bitLength >> UInt64(shift)))
            }
            var schedule = [UInt32](repeating: 0, count: 64)
            var blockStart = 0
            while blockStart < padded.count {
                LoomWireSHA256.compress(padded, at: blockStart, state: &finalState, schedule: &schedule)
                blockStart += LoomWireSHA256.blockLength
            }
            var output: [UInt8] = []
            output.reserveCapacity(LoomWireSHA256.digestLength)
            for word in finalState {
                output.append(UInt8(truncatingIfNeeded: word >> 24))
                output.append(UInt8(truncatingIfNeeded: word >> 16))
                output.append(UInt8(truncatingIfNeeded: word >> 8))
                output.append(UInt8(truncatingIfNeeded: word))
            }
            return output
        }
    }

    private static func rotateRight(_ value: UInt32, _ count: UInt32) -> UInt32 {
        (value >> count) | (value << (32 - count))
    }

    private static func compress<C: Collection>(
        _ bytes: C,
        at blockStart: C.Index,
        state: inout [UInt32],
        schedule: inout [UInt32]
    ) where C.Element == UInt8 {
        var cursor = blockStart
        for index in 0..<16 {
            let b0 = UInt32(bytes[cursor])
            bytes.formIndex(after: &cursor)
            let b1 = UInt32(bytes[cursor])
            bytes.formIndex(after: &cursor)
            let b2 = UInt32(bytes[cursor])
            bytes.formIndex(after: &cursor)
            let b3 = UInt32(bytes[cursor])
            bytes.formIndex(after: &cursor)
            schedule[index] = (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
        }
        for index in 16..<64 {
            let early = schedule[index - 15]
            let late = schedule[index - 2]
            let sigma0 = rotateRight(early, 7) ^ rotateRight(early, 18) ^ (early >> 3)
            let sigma1 = rotateRight(late, 17) ^ rotateRight(late, 19) ^ (late >> 10)
            schedule[index] = schedule[index - 16] &+ sigma0 &+ schedule[index - 7] &+ sigma1
        }
        var a = state[0], b = state[1], c = state[2], d = state[3]
        var e = state[4], f = state[5], g = state[6], h = state[7]
        for index in 0..<64 {
            let sum1 = rotateRight(e, 6) ^ rotateRight(e, 11) ^ rotateRight(e, 25)
            let choice = (e & f) ^ (~e & g)
            let first = h &+ sum1 &+ choice &+ roundConstants[index] &+ schedule[index]
            let sum0 = rotateRight(a, 2) ^ rotateRight(a, 13) ^ rotateRight(a, 22)
            let majority = (a & b) ^ (a & c) ^ (b & c)
            let second = sum0 &+ majority
            h = g
            g = f
            f = e
            e = d &+ first
            d = c
            c = b
            b = a
            a = first &+ second
        }
        state[0] = state[0] &+ a
        state[1] = state[1] &+ b
        state[2] = state[2] &+ c
        state[3] = state[3] &+ d
        state[4] = state[4] &+ e
        state[5] = state[5] &+ f
        state[6] = state[6] &+ g
        state[7] = state[7] &+ h
    }

    package static func hmac(key: [UInt8], message: [UInt8]) -> [UInt8] {
        var block = key.count > blockLength ? digest(key) : key
        block.append(contentsOf: repeatElement(0, count: blockLength - block.count))
        var inner = block.map { $0 ^ 0x36 }
        inner.append(contentsOf: message)
        var outer = block.map { $0 ^ 0x5c }
        outer.append(contentsOf: digest(inner))
        return digest(outer)
    }

    package static func digest<C: Collection>(_ message: C) -> [UInt8] where C.Element == UInt8 {
        var hasher = Hasher()
        hasher.update(message)
        return hasher.finalize()
    }
}
