struct Modulus {
    typealias Limbs = [UInt64]

    let limbs: Limbs
    let one: Limbs
    private let square: Limbs
    private let inverse: UInt64

    init?(_ limbs: Limbs, plain: Bool = false) {
        let count = limbs.count
        guard count > 1, limbs[0] & 1 == 1, limbs[count - 1] != 0 else { return nil }
        self.limbs = limbs
        var inverse: UInt64 = (limbs[0] &* 3) ^ 2
        inverse = inverse &* (2 &- limbs[0] &* inverse)
        inverse = inverse &* (2 &- limbs[0] &* inverse)
        inverse = inverse &* (2 &- limbs[0] &* inverse)
        inverse = inverse &* (2 &- limbs[0] &* inverse)
        self.inverse = 0 &- inverse
        let top = 63 - limbs[count - 1].leadingZeroBitCount
        var value = Limbs(repeating: 0, count: count)
        value[count - 1] = 1 << UInt64(top)
        for _ in top..<64 { value = Self.sum(value, value, limbs) }
        one = value
        if !plain {
            for _ in 0..<count { value = Self.sum(value, value, limbs) }
            for _ in 0..<6 { value = Self.multiply(value, value, limbs, self.inverse) }
        }
        square = value
    }

    static func limbs(_ bytes: [UInt8], count: Int) -> Limbs? {
        limbs(bytes[...], count: count)
    }

    static func limbs(_ bytes: ArraySlice<UInt8>, count: Int) -> Limbs? {
        let n = bytes.count
        guard n <= count * 8 else { return nil }
        var result = Limbs(repeating: 0, count: count)
        let base = bytes.startIndex
        let full = n >> 3
        var pos = base &+ n
        for i in 0..<full {
            pos &-= 8
            let w0 = UInt64(bytes[pos]) << 56 | UInt64(bytes[pos &+ 1]) << 48
            let w1 = UInt64(bytes[pos &+ 2]) << 40 | UInt64(bytes[pos &+ 3]) << 32
            let w2 = UInt64(bytes[pos &+ 4]) << 24 | UInt64(bytes[pos &+ 5]) << 16
            let w3 = UInt64(bytes[pos &+ 6]) << 8 | UInt64(bytes[pos &+ 7])
            result[i] = w0 | w1 | w2 | w3
        }
        if pos > base {
            var word: UInt64 = 0
            for idx in base..<pos { word = word << 8 | UInt64(bytes[idx]) }
            result[full] = word
        }
        return result
    }

    static func less(_ a: Limbs, _ b: Limbs) -> Bool {
        for index in (0..<a.count).reversed() where a[index] != b[index] { return a[index] < b[index] }
        return false
    }

    static func difference(_ a: Limbs, _ b: Limbs) -> (Limbs, Bool) {
        var result = a
        var borrow: UInt64 = 0
        for index in 0..<a.count {
            let (first, low) = a[index].subtractingReportingOverflow(b[index])
            let (second, high) = first.subtractingReportingOverflow(borrow)
            result[index] = second
            borrow = low || high ? 1 : 0
        }
        return (result, borrow != 0)
    }

    static func total(_ a: Limbs, _ b: Limbs) -> (Limbs, Bool) {
        var result = a
        var carry: UInt64 = 0
        for index in 0..<a.count {
            let (first, low) = a[index].addingReportingOverflow(b[index])
            let (second, high) = first.addingReportingOverflow(carry)
            result[index] = second
            carry = low || high ? 1 : 0
        }
        return (result, carry != 0)
    }

    private static func reduce(_ value: Limbs, carry: Bool, _ limbs: Limbs) -> Limbs {
        let (result, borrow) = difference(value, limbs)
        return carry || !borrow ? result : value
    }

    private static func sum(_ a: Limbs, _ b: Limbs, _ limbs: Limbs) -> Limbs {
        let (result, carry) = total(a, b)
        return reduce(result, carry: carry, limbs)
    }

    func reduce(_ value: Limbs) -> Limbs { Self.reduce(value, carry: false, limbs) }

    func add(_ a: Limbs, _ b: Limbs) -> Limbs { Self.sum(a, b, limbs) }

    func subtract(_ a: Limbs, _ b: Limbs) -> Limbs {
        let (result, borrow) = Self.difference(a, b)
        return borrow ? Self.total(result, limbs).0 : result
    }

    func multiply(_ a: Limbs, _ b: Limbs) -> Limbs { Self.multiply(a, b, limbs, inverse) }

    private static func multiply(_ a: Limbs, _ b: Limbs, _ limbs: Limbs, _ inverse: UInt64) -> Limbs {
        let count = limbs.count
        var total = Limbs(repeating: 0, count: count)
        var extra: UInt64 = 0
        for row in 0..<count {
            let digit = a[row]
            var (carry, low) = accumulate(digit, b[0], total[0], 0)
            let factor = low &* inverse
            var (second, _) = accumulate(factor, limbs[0], low, 0)
            for index in 1..<count {
                (carry, low) = accumulate(digit, b[index], total[index], carry)
                (second, total[index - 1]) = accumulate(factor, limbs[index], low, second)
            }
            let (top, over) = extra.addingReportingOverflow(carry)
            let (last, more) = top.addingReportingOverflow(second)
            total[count - 1] = last
            extra = (over ? 1 : 0) + (more ? 1 : 0)
        }
        return reduce(total, carry: extra != 0, limbs)
    }

    @inline(__always)
    private static func accumulate(_ a: UInt64, _ b: UInt64, _ base: UInt64, _ carry: UInt64) -> (UInt64, UInt64) {
        var (high, low) = a.multipliedFullWidth(by: b)
        var over: Bool
        (low, over) = low.addingReportingOverflow(base)
        if over { high &+= 1 }
        (low, over) = low.addingReportingOverflow(carry)
        if over { high &+= 1 }
        return (high, low)
    }

    func enter(_ value: Limbs) -> Limbs { multiply(value, square) }

    func leave(_ value: Limbs) -> Limbs {
        var unit = Limbs(repeating: 0, count: limbs.count)
        unit[0] = 1
        return multiply(value, unit)
    }

    func inverse(_ value: Limbs) -> Limbs {
        var a = value, b = limbs, x = [1] + Limbs(repeating: 0, count: limbs.count - 1), y = Limbs(repeating: 0, count: limbs.count)
        var isZero = value == y
        while !isZero {
            while a[0] & 1 == 0 {
                let zeros = UInt64(min(63, a[0].trailingZeroBitCount))
                for index in 0..<a.count - 1 { a[index] = a[index] >> zeros | a[index + 1] << (64 - zeros) }
                a[a.count - 1] >>= zeros
                halve(&x, zeros)
            }
            if Self.less(a, b) {
                swap(&a, &b)
                swap(&x, &y)
            }
            isZero = Self.subtract(b, from: &a).isZero
            if Self.subtract(y, from: &x).borrow {
                var carry: UInt64 = 0
                for index in x.indices { (carry, x[index]) = Self.accumulate(limbs[index], 1, x[index], carry) }
            }
        }
        return y
    }

    private static func subtract(_ other: Limbs, from value: inout Limbs) -> (borrow: Bool, isZero: Bool) {
        var borrow = false, all: UInt64 = 0
        for index in value.indices {
            let (first, low) = value[index].subtractingReportingOverflow(other[index]), (word, high) = first.subtractingReportingOverflow(borrow ? 1 : 0)
            value[index] = word
            all |= word
            borrow = low || high
        }
        return (borrow, all == 0)
    }

    private func halve(_ value: inout Limbs, _ times: UInt64) {
        let factor = value[0] &* inverse & (1 << times - 1)
        var (carry, low) = Self.accumulate(factor, limbs[0], value[0], 0)
        for index in 1..<value.count {
            let word: UInt64
            (carry, word) = Self.accumulate(factor, limbs[index], value[index], carry)
            value[index - 1] = low >> times | word << (64 - times)
            low = word
        }
        value[value.count - 1] = low >> times | carry << (64 - times)
    }

    func power(_ base: Limbs, _ exponent: Limbs) -> Limbs {
        var result = one
        var started = false
        for index in (0..<(exponent.count * 64)).reversed() {
            if started { result = multiply(result, result) }
            guard exponent[index / 64] >> UInt64(index % 64) & 1 == 1 else { continue }
            result = started ? multiply(result, base) : base
            started = true
        }
        return result
    }
}

private protocol LimbRadix {
    static var bits: Int { get }
    static var shift: UInt64 { get }
    static var complement: UInt64 { get }
    static var mask: UInt64 { get }
}

private enum Radix60: LimbRadix {
    static var bits: Int { 60 }
    static var shift: UInt64 { 60 }
    static var complement: UInt64 { 4 }
    static var mask: UInt64 { (1 << 60) - 1 }
}

private enum Radix61: LimbRadix {
    static var bits: Int { 61 }
    static var shift: UInt64 { 61 }
    static var complement: UInt64 { 3 }
    static var mask: UInt64 { (1 << 61) - 1 }
}

#if compiler(>=6.2)
@available(macOS 26.0, iOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
private struct InlineSpec<let Cap: Int, let PadCap: Int, let ProdCap: Int> {}
#endif

enum RSASignature {
    private static let digestInfo: [UInt8] = [
        0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20
    ]

    static func verify(_ signature: [UInt8], digest: [UInt8], modulus: [UInt8], exponent: [UInt8]) -> Bool {
        verify(signature[...], digest: digest, modulus: modulus[...], exponent: exponent[...])
    }

    static func verify(_ signature: ArraySlice<UInt8>, digest: [UInt8], modulus: ArraySlice<UInt8>, exponent: ArraySlice<UInt8>) -> Bool {
        #if compiler(>=6.2)
        if #available(macOS 26.0, iOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *) {
            let size = modulus.count
            if size <= 256 {
                return verifyInline(signature, digest: digest, modulus: modulus, exponent: exponent, spec: InlineSpec<35, 41, 71>.self, radix: Radix61.self)
            }
            if size <= 480 {
                return verifyInline(signature, digest: digest, modulus: modulus, exponent: exponent, spec: InlineSpec<64, 70, 129>.self, radix: Radix61.self)
            }
            return verifyInline(signature, digest: digest, modulus: modulus, exponent: exponent, spec: InlineSpec<137, 143, 275>.self, radix: Radix60.self)
        }
        #endif
        return verifyPortable(signature, digest: digest, modulus: modulus, exponent: exponent)
    }

    static func verifyPortable(_ signature: [UInt8], digest: [UInt8], modulus: [UInt8], exponent: [UInt8]) -> Bool {
        verifyPortable(signature[...], digest: digest, modulus: modulus[...], exponent: exponent[...])
    }

    static func verifyPortable(_ signature: ArraySlice<UInt8>, digest: [UInt8], modulus: ArraySlice<UInt8>, exponent: ArraySlice<UInt8>) -> Bool {
        modulus.count <= 480
            ? verifyArray(signature, digest: digest, modulus: modulus, exponent: exponent, radix: Radix61.self)
            : verifyArray(signature, digest: digest, modulus: modulus, exponent: exponent, radix: Radix60.self)
    }

    @inline(__always)
    private static func addProd(_ lo: inout UInt64, _ hi: inout UInt64, _ a: UInt64, _ b: UInt64) {
        let p = a.multipliedFullWidth(by: b)
        let (s, o) = lo.addingReportingOverflow(p.low)
        lo = s
        hi &+= p.high &+ (o ? 1 : 0)
    }

    @inline(__always)
    private static func add128(_ lo: inout UInt64, _ hi: inout UInt64, _ dlo: UInt64, _ dhi: UInt64) {
        let (s, o) = lo.addingReportingOverflow(dlo)
        lo = s
        hi &+= dhi &+ (o ? 1 : 0)
    }

    @inline(__always)
    private static func loadExponent(_ bytes: ArraySlice<UInt8>) -> UInt64? {
        let count = bytes.count
        guard count > 0, count <= 8, bytes[bytes.endIndex &- 1] & 1 == 1 else { return nil }
        var word: UInt64 = 0
        for byte in bytes { word = word << 8 | UInt64(byte) }
        return word > 1 ? word : nil
    }

    @inline(__always)
    private static func hasNonZeroTopWord(_ modulus: ArraySlice<UInt8>) -> Bool {
        let rem = modulus.count & 7
        let topCount = rem == 0 ? 8 : rem
        let start = modulus.startIndex
        for offset in 0..<topCount where modulus[start &+ offset] != 0 { return true }
        return false
    }

    @inline(__always)
    private static func loadRadixArray<R: LimbRadix>(_ bytes: ArraySlice<UInt8>, count: Int, radix _: R.Type) -> [UInt64] {
        var out = [UInt64](repeating: 0, count: count)
        let base = bytes.startIndex
        var pos = base &+ bytes.count
        var outIndex = 0
        var bitBuf: UInt64 = 0
        var bitsInBuf: UInt64 = 0
        while pos &- base >= 8 {
            pos &-= 8
            let w0 = UInt64(bytes[pos]) << 56 | UInt64(bytes[pos &+ 1]) << 48
            let w1 = UInt64(bytes[pos &+ 2]) << 40 | UInt64(bytes[pos &+ 3]) << 32
            let w2 = UInt64(bytes[pos &+ 4]) << 24 | UInt64(bytes[pos &+ 5]) << 16
            let w3 = UInt64(bytes[pos &+ 6]) << 8 | UInt64(bytes[pos &+ 7])
            let word = w0 | w1 | w2 | w3
            out[outIndex] = (bitBuf | (word << bitsInBuf)) & R.mask
            outIndex &+= 1
            let used = R.shift &- bitsInBuf
            bitBuf = word >> used
            bitsInBuf = 64 &- used
            if bitsInBuf >= R.shift {
                out[outIndex] = bitBuf & R.mask
                outIndex &+= 1
                bitBuf >>= R.shift
                bitsInBuf &-= R.shift
            }
        }
        if pos > base {
            var word: UInt64 = 0
            for idx in base..<pos { word = word << 8 | UInt64(bytes[idx]) }
            let remBits = UInt64((pos &- base) * 8)
            let combined = bitBuf | (word << bitsInBuf)
            if bitsInBuf &+ remBits >= R.shift {
                out[outIndex] = combined & R.mask
                outIndex &+= 1
                let used = R.shift &- bitsInBuf
                bitBuf = word >> used
                bitsInBuf = (bitsInBuf &+ remBits) &- R.shift
            } else {
                bitBuf = combined
                bitsInBuf &+= remBits
            }
        }
        if bitsInBuf > 0 && outIndex < count {
            out[outIndex] = bitBuf & R.mask
        }
        return out
    }

    @inline(__always)
    private static func montInverse<R: LimbRadix>(_ low: UInt64, radix _: R.Type) -> UInt64 {
        var inv: UInt64 = (low &* 3) ^ 2
        inv = (inv &* (2 &- low &* inv)) & R.mask
        inv = (inv &* (2 &- low &* inv)) & R.mask
        inv = (inv &* (2 &- low &* inv)) & R.mask
        inv = (inv &* (2 &- low &* inv)) & R.mask
        return (0 &- inv) & R.mask
    }

    @inline(__always)
    private static func lessArray(_ a: [UInt64], _ b: [UInt64]) -> Bool {
        var idx = a.count - 1
        while idx >= 0 {
            let av = a[idx], bv = b[idx]
            if av != bv { return av < bv }
            idx -= 1
        }
        return false
    }

    @inline(__always)
    private static func expectedByte(_ posFromEnd: Int, size: Int, digest: [UInt8]) -> UInt8 {
        if posFromEnd < 32 { return digest[31 &- posFromEnd] }
        if posFromEnd < 51 { return digestInfo[50 &- posFromEnd] }
        if posFromEnd == 51 { return 0 }
        if posFromEnd < size &- 2 { return 0xff }
        if posFromEnd == size &- 2 { return 1 }
        return 0
    }

    @inline(__always)
    private static func matchesExpectedArray<R: LimbRadix>(_ value: [UInt64], size: Int, digest: [UInt8], radix _: R.Type) -> Bool {
        let count64 = (size + 7) >> 3
        let count = value.count
        var byteIndex = 0
        var limb64Index = 0
        var rIndex = 0
        var rBit: UInt64 = 0
        while limb64Index < count64 {
            var word: UInt64 = 0
            if rIndex < count {
                word = value[rIndex] >> rBit
                let avail = R.shift &- rBit
                if avail < 64 {
                    rIndex &+= 1
                    if rIndex < count {
                        word |= value[rIndex] << avail
                        let used = 64 &- avail
                        if used >= R.shift {
                            rIndex &+= 1
                            if rIndex < count && used > R.shift {
                                word |= value[rIndex] << (avail &+ R.shift)
                            }
                            rBit = used &- R.shift
                        } else {
                            rBit = used
                        }
                    } else {
                        rBit = 0
                    }
                } else {
                    rBit = 0
                }
            }
            var expected: UInt64 = 0
            if limb64Index >= 7 && byteIndex + 8 <= size - 2 {
                expected = .max
                byteIndex += 8
            } else {
                for shift in 0..<8 {
                    let b = byteIndex < size ? expectedByte(byteIndex, size: size, digest: digest) : 0
                    expected |= UInt64(b) << UInt64(shift &* 8)
                    byteIndex += 1
                }
            }
            if word != expected { return false }
            limb64Index &+= 1
        }
        return true
    }

    #if compiler(>=6.2)
    @available(macOS 26.0, iOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
    @inline(__always)
    private static func loadRadixSpan<R: LimbRadix>(_ bytes: ArraySlice<UInt8>, count: Int, into out: inout MutableSpan<UInt64>, radix _: R.Type) {
        let base = bytes.startIndex
        var pos = base &+ bytes.count
        var outIndex = 0
        var bitBuf: UInt64 = 0
        var bitsInBuf: UInt64 = 0
        while pos &- base >= 8 {
            pos &-= 8
            let w0 = UInt64(bytes[pos]) << 56 | UInt64(bytes[pos &+ 1]) << 48
            let w1 = UInt64(bytes[pos &+ 2]) << 40 | UInt64(bytes[pos &+ 3]) << 32
            let w2 = UInt64(bytes[pos &+ 4]) << 24 | UInt64(bytes[pos &+ 5]) << 16
            let w3 = UInt64(bytes[pos &+ 6]) << 8 | UInt64(bytes[pos &+ 7])
            let word = w0 | w1 | w2 | w3
            out[outIndex] = (bitBuf | (word << bitsInBuf)) & R.mask
            outIndex &+= 1
            let used = R.shift &- bitsInBuf
            bitBuf = word >> used
            bitsInBuf = 64 &- used
            if bitsInBuf >= R.shift {
                out[outIndex] = bitBuf & R.mask
                outIndex &+= 1
                bitBuf >>= R.shift
                bitsInBuf &-= R.shift
            }
        }
        if pos > base {
            var word: UInt64 = 0
            for idx in base..<pos { word = word << 8 | UInt64(bytes[idx]) }
            let remBits = UInt64((pos &- base) * 8)
            let combined = bitBuf | (word << bitsInBuf)
            if bitsInBuf &+ remBits >= R.shift {
                out[outIndex] = combined & R.mask
                outIndex &+= 1
                let used = R.shift &- bitsInBuf
                bitBuf = word >> used
                bitsInBuf = (bitsInBuf &+ remBits) &- R.shift
            } else {
                bitBuf = combined
                bitsInBuf &+= remBits
            }
        }
        if bitsInBuf > 0 && outIndex < count {
            out[outIndex] = bitBuf & R.mask
        }
    }

    @available(macOS 26.0, iOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
    @inline(__always)
    private static func lessSpan(_ a: Span<UInt64>, _ b: Span<UInt64>, count: Int) -> Bool {
        var idx = count - 1
        while idx >= 0 {
            let av = a[idx], bv = b[idx]
            if av != bv { return av < bv }
            idx -= 1
        }
        return false
    }

    @available(macOS 26.0, iOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
    @inline(__always)
    private static func matchesExpectedSpan<R: LimbRadix>(_ value: Span<UInt64>, count: Int, size: Int, digest: [UInt8], radix _: R.Type) -> Bool {
        let count64 = (size + 7) >> 3
        var byteIndex = 0
        var limb64Index = 0
        var rIndex = 0
        var rBit: UInt64 = 0
        while limb64Index < count64 {
            var word: UInt64 = 0
            if rIndex < count {
                word = value[rIndex] >> rBit
                let avail = R.shift &- rBit
                if avail < 64 {
                    rIndex &+= 1
                    if rIndex < count {
                        word |= value[rIndex] << avail
                        let used = 64 &- avail
                        if used >= R.shift {
                            rIndex &+= 1
                            if rIndex < count && used > R.shift {
                                word |= value[rIndex] << (avail &+ R.shift)
                            }
                            rBit = used &- R.shift
                        } else {
                            rBit = used
                        }
                    } else {
                        rBit = 0
                    }
                } else {
                    rBit = 0
                }
            }
            var expected: UInt64 = 0
            if limb64Index >= 7 && byteIndex + 8 <= size - 2 {
                expected = .max
                byteIndex += 8
            } else {
                for shift in 0..<8 {
                    let b = byteIndex < size ? expectedByte(byteIndex, size: size, digest: digest) : 0
                    expected |= UInt64(b) << UInt64(shift &* 8)
                    byteIndex += 1
                }
            }
            if word != expected { return false }
            limb64Index &+= 1
        }
        return true
    }

    @available(macOS 26.0, iOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
    @inline(__always)
    private static func col4Span(_ a: Span<UInt64>, _ bPad: Span<UInt64>, bOff: Int) -> (UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64) {
        let len = a.count
        var lo0: UInt64 = 0, hi0: UInt64 = 0
        var lo1: UInt64 = 0, hi1: UInt64 = 0
        var lo2: UInt64 = 0, hi2: UInt64 = 0
        var lo3: UInt64 = 0, hi3: UInt64 = 0
        var b0 = bPad[bOff]
        var b1 = bPad[bOff + 1]
        var b2 = bPad[bOff + 2]
        let bTail = bPad.extracting((bOff + 3)..<(bOff + 3 + len))
        for t in 0..<len {
            let ai = a[t]
            let b3 = bTail[t]
            addProd(&lo0, &hi0, ai, b3)
            addProd(&lo1, &hi1, ai, b2)
            addProd(&lo2, &hi2, ai, b1)
            addProd(&lo3, &hi3, ai, b0)
            b0 = b1; b1 = b2; b2 = b3
        }
        return (lo0, hi0, lo1, hi1, lo2, hi2, lo3, hi3)
    }

    @available(macOS 26.0, iOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
    private static func shiftedBlocked4Inline<let Cap: Int, R: LimbRadix>(_ val: Span<UInt64>, _ limbs: Span<UInt64>, _ n: Int,
                                                                          into restBuf: inout InlineArray<Cap, UInt64>, radix _: R.Type) {
        var mLen = n
        while mLen > 1 && limbs[mLen - 1] == 0 { mLen -= 1 }
        var rest = restBuf.mutableSpan
        for i in 0..<n { rest[i] = val[i] }

        var tm0 = limbs[mLen - 5] &+ 1
        var tm1 = limbs[mLen - 4] &+ (tm0 >> R.shift); tm0 &= R.mask
        var tm2 = limbs[mLen - 3] &+ (tm1 >> R.shift); tm1 &= R.mask
        var tm3 = limbs[mLen - 2] &+ (tm2 >> R.shift); tm2 &= R.mask
        var tm4 = limbs[mLen - 1] &+ (tm3 >> R.shift); tm3 &= R.mask
        let overflowTop = (tm4 >> R.shift) != 0
        if overflowTop { tm4 &= R.mask }

        let topLimb = limbs[mLen - 1]
        let s = UInt64(topLimb.leadingZeroBitCount)
        let dNorm: UInt64
        if s < R.shift { dNorm = (topLimb << s) | (limbs[mLen - 2] >> (R.shift &- s)) }
        else if s == R.shift { dNorm = (topLimb << R.shift) | limbs[mLen - 2] }
        else { let s3 = s &- R.shift; dNorm = (topLimb << s) | (limbs[mLen - 2] << s3) | (limbs[mLen - 3] >> (R.shift &- s3)) }
        let qInv: UInt64 = dNorm == .max ? 0 : (dNorm &+ 1).dividingFullWidth((~(dNorm &+ 1), .max)).quotient

        @inline(__always)
        func topRatio(_ w4: UInt64, _ w3: UInt64, _ w2: UInt64) -> UInt64 {
            let rH: UInt64
            if s < R.shift { rH = (w4 << s) | (w3 >> (R.shift &- s)) }
            else if s == R.shift { rH = (w4 << R.shift) | w3 }
            else { let s3 = s &- R.shift; rH = (w4 << s) | (w3 << s3) | (w2 >> (R.shift &- s3)) }
            let high = rH >> R.complement
            let low = rH << R.shift
            if dNorm == .max { return high }
            let (q1, q0) = qInv.multipliedFullWidth(by: high)
            let (_, c) = q0.addingReportingOverflow(low)
            return q1 &+ high &+ (c ? 1 : 0)
        }

        @inline(__always)
        func step5(_ r0: inout UInt64, _ r1: inout UInt64, _ r2: inout UInt64, _ r3: inout UInt64, _ r4: inout UInt64) -> UInt64 {
            var d = topRatio(r4, r3, r2)
            if d > R.mask { d = R.mask }
            var borrow: UInt64 = 0
            var prev: UInt64 = 0
            @inline(__always)
            func sub1(_ limb: UInt64, _ cur: UInt64) -> UInt64 {
                let p = d.multipliedFullWidth(by: limb)
                let sub = (p.low & R.mask) &+ borrow
                let diff = prev &- (sub & R.mask)
                let bOut = diff >> 63
                prev = cur
                borrow = ((p.high << R.complement) | (p.low >> R.shift)) &+ (sub >> R.shift) &+ bOut
                return diff &+ (bOut << R.shift)
            }
            r0 = sub1(tm0, r0); r1 = sub1(tm1, r1); r2 = sub1(tm2, r2); r3 = sub1(tm3, r3); r4 = sub1(tm4, r4)
            var extra = prev &- borrow
            while d < R.mask && (extra != 0 || r4 > tm4 || (r4 == tm4 && (r3 > tm3 || (r3 == tm3 && (r2 > tm2 || (r2 == tm2 && (r1 > tm1 || (r1 == tm1 && r0 >= tm0)))))))) {
                var sb: UInt64 = 0
                var df = r0 &- tm0; sb = df >> 63; r0 = df &+ (sb << R.shift)
                df = r1 &- tm1 &- sb; sb = df >> 63; r1 = df &+ (sb << R.shift)
                df = r2 &- tm2 &- sb; sb = df >> 63; r2 = df &+ (sb << R.shift)
                df = r3 &- tm3 &- sb; sb = df >> 63; r3 = df &+ (sb << R.shift)
                df = r4 &- tm4 &- sb; sb = df >> 63; r4 = df &+ (sb << R.shift)
                extra &-= sb
                d &+= 1
            }
            return d
        }

        let mSpan = limbs.extracting(0..<mLen)
        var remaining = n
        if !overflowTop && mLen >= 5 {
            while remaining >= 4 {
                var tr0 = rest[mLen - 5], tr1 = rest[mLen - 4], tr2 = rest[mLen - 3], tr3 = rest[mLen - 2], tr4 = rest[mLen - 1]
                let d3 = step5(&tr0, &tr1, &tr2, &tr3, &tr4)
                let d2 = step5(&tr0, &tr1, &tr2, &tr3, &tr4)
                let d1 = step5(&tr0, &tr1, &tr2, &tr3, &tr4)
                let d0 = step5(&tr0, &tr1, &tr2, &tr3, &tr4)

                var m0: UInt64 = 0, m1: UInt64 = 0, m2: UInt64 = 0
                var r0: UInt64 = 0, r1: UInt64 = 0, r2: UInt64 = 0, r3: UInt64 = 0
                var cLo: UInt64 = 0, cHi: UInt64 = 0
                var subBorrow: UInt64 = 0
                for j in 0..<mLen {
                    let m3 = mSpan[j]
                    let p0 = d0.multipliedFullWidth(by: m3)
                    let p1 = d1.multipliedFullWidth(by: m2)
                    let p2 = d2.multipliedFullWidth(by: m1)
                    let p3 = d3.multipliedFullWidth(by: m0)

                    let (s01, o01) = p0.low.addingReportingOverflow(p1.low)
                    let h01 = p0.high &+ p1.high &+ (o01 ? 1 : 0)
                    let (s23, o23) = p2.low.addingReportingOverflow(p3.low)
                    let h23 = p2.high &+ p3.high &+ (o23 ? 1 : 0)
                    let (st, ot) = s01.addingReportingOverflow(s23)
                    let ht = h01 &+ h23 &+ (ot ? 1 : 0)
                    let (lo, ol) = cLo.addingReportingOverflow(st)
                    let hi = cHi &+ ht &+ (ol ? 1 : 0)

                    let prodJ = lo & R.mask
                    cLo = (hi << R.complement) | (lo >> R.shift)
                    cHi = hi >> R.shift

                    let rVal = r0
                    r0 = r1; r1 = r2; r2 = r3; r3 = rest[j]
                    let df = rVal &- prodJ &- subBorrow
                    let b = df >> 63
                    rest[j] = df &+ (b << R.shift)
                    subBorrow = b

                    m0 = m1; m1 = m2; m2 = m3
                }
                var pTailLo = cLo, pTailHi = cHi
                addProd(&pTailLo, &pTailHi, d1, m2)
                addProd(&pTailLo, &pTailHi, d2, m1)
                addProd(&pTailLo, &pTailHi, d3, m0)
                let df0 = r0 &- (pTailLo & R.mask) &- subBorrow
                let b0 = df0 >> 63
                var extra = df0 &+ (b0 << R.shift)
                while extra != 0 || rest[mLen - 1] >= topLimb {
                    if extra == 0 && rest[mLen - 1] == topLimb {
                        var isLess = false
                        var idx = mLen - 2
                        while idx >= 0 {
                            let rv = rest[idx], lv = limbs[idx]
                            if rv != lv { isLess = rv < lv; break }
                            idx -= 1
                        }
                        if isLess { break }
                    }
                    var sb: UInt64 = 0
                    for idx in 0..<mLen {
                        let df = rest[idx] &- limbs[idx] &- sb
                        let b = df >> 63
                        rest[idx] = df &+ (b << R.shift)
                        sb = b
                    }
                    extra &-= sb
                }
                remaining -= 4
            }
        }
        while remaining > 0 {
            let digit = topRatio(rest[mLen - 1], rest[mLen - 2], rest[mLen - 3])
            var borrow: UInt64 = 0
            var previous: UInt64 = 0
            for index in 0..<mLen {
                let p = digit.multipliedFullWidth(by: limbs[index])
                let sub = (p.low & R.mask) &+ borrow
                let prev = previous
                previous = rest[index]
                let diff = prev &- (sub & R.mask)
                let bOut = diff >> 63
                rest[index] = diff &+ (bOut << R.shift)
                borrow = ((p.high << R.complement) | (p.low >> R.shift)) &+ (sub >> R.shift) &+ bOut
            }
            var extra = previous &- borrow
            while extra != 0 || rest[mLen - 1] >= topLimb {
                if extra == 0 && rest[mLen - 1] == topLimb {
                    var isLess = false
                    var idx = mLen - 2
                    while idx >= 0 {
                        let rv = rest[idx], lv = limbs[idx]
                        if rv != lv { isLess = rv < lv; break }
                        idx -= 1
                    }
                    if isLess { break }
                }
                var sb: UInt64 = 0
                for idx in 0..<mLen {
                    let df = rest[idx] &- limbs[idx] &- sb
                    let b = df >> 63
                    rest[idx] = df &+ (b << R.shift)
                    sb = b
                }
                extra &-= sb
            }
            remaining -= 1
        }
    }

    @available(macOS 26.0, iOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
    @inline(__always)
    private static func montReduceInline<let Cap: Int, let ProdCap: Int, R: LimbRadix>(
        _ prodBuf: inout InlineArray<ProdCap, UInt64>, _ limbs: Span<UInt64>, _ revLimbsPad: Span<UInt64>,
        _ n: Int, _ inv: UInt64, _ outBuf: inout InlineArray<Cap, UInt64>, radix _: R.Type
    ) {
        var prod = prodBuf.mutableSpan
        var out = outBuf.mutableSpan
        let m0 = limbs[0], m1 = limbs[1], m2 = limbs[2], m3 = limbs[3]
        var carryLo: UInt64 = 0, carryHi: UInt64 = 0
        var k = 0
        while k + 4 <= n {
            var lo0: UInt64 = 0, hi0: UInt64 = 0
            var lo1: UInt64 = 0, hi1: UInt64 = 0
            var lo2: UInt64 = 0, hi2: UInt64 = 0
            var lo3: UInt64 = 0, hi3: UInt64 = 0
            if k > 0 {
                let bOff = n - 1 - k
                (lo0, hi0, lo1, hi1, lo2, hi2, lo3, hi3) = col4Span(out.span.extracting(0..<k), revLimbsPad, bOff: bOff)
            }
            add128(&carryLo, &carryHi, lo0, hi0); let (s0, o0) = carryLo.addingReportingOverflow(prod[k]); carryLo = s0; if o0 { carryHi &+= 1 }
            let q0 = (carryLo &* inv) & R.mask; addProd(&carryLo, &carryHi, q0, m0); carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift

            add128(&carryLo, &carryHi, lo1, hi1); let (s1, o1) = carryLo.addingReportingOverflow(prod[k + 1]); carryLo = s1; if o1 { carryHi &+= 1 }
            addProd(&carryLo, &carryHi, q0, m1); let q1 = (carryLo &* inv) & R.mask; addProd(&carryLo, &carryHi, q1, m0); carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift

            add128(&carryLo, &carryHi, lo2, hi2); let (s2, o2) = carryLo.addingReportingOverflow(prod[k + 2]); carryLo = s2; if o2 { carryHi &+= 1 }
            addProd(&carryLo, &carryHi, q0, m2); addProd(&carryLo, &carryHi, q1, m1); let q2 = (carryLo &* inv) & R.mask; addProd(&carryLo, &carryHi, q2, m0); carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift

            add128(&carryLo, &carryHi, lo3, hi3); let (s3, o3) = carryLo.addingReportingOverflow(prod[k + 3]); carryLo = s3; if o3 { carryHi &+= 1 }
            addProd(&carryLo, &carryHi, q0, m3); addProd(&carryLo, &carryHi, q1, m2); addProd(&carryLo, &carryHi, q2, m1); let q3 = (carryLo &* inv) & R.mask; addProd(&carryLo, &carryHi, q3, m0); carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift

            out[k] = q0; out[k + 1] = q1; out[k + 2] = q2; out[k + 3] = q3
            k += 4
        }
        let rem = n - k
        if rem > 0 {
            let bOff = n - 1 - k
            let (lo0, hi0, lo1, hi1, lo2, hi2, _, _) = col4Span(out.span.extracting(0..<k), revLimbsPad, bOff: bOff)
            add128(&carryLo, &carryHi, lo0, hi0); let (s0, o0) = carryLo.addingReportingOverflow(prod[k]); carryLo = s0; if o0 { carryHi &+= 1 }
            let q0 = (carryLo &* inv) & R.mask; out[k] = q0; addProd(&carryLo, &carryHi, q0, m0); carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
            if rem >= 2 {
                add128(&carryLo, &carryHi, lo1, hi1); let (s1, o1) = carryLo.addingReportingOverflow(prod[k + 1]); carryLo = s1; if o1 { carryHi &+= 1 }
                addProd(&carryLo, &carryHi, q0, m1); let q1 = (carryLo &* inv) & R.mask; out[k + 1] = q1; addProd(&carryLo, &carryHi, q1, m0); carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
                if rem == 3 {
                    add128(&carryLo, &carryHi, lo2, hi2); let (s2, o2) = carryLo.addingReportingOverflow(prod[k + 2]); carryLo = s2; if o2 { carryHi &+= 1 }
                    addProd(&carryLo, &carryHi, q0, m2); addProd(&carryLo, &carryHi, q1, m1); let q2 = (carryLo &* inv) & R.mask; out[k + 2] = q2; addProd(&carryLo, &carryHi, q2, m0); carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
                }
            }
        }
        do {
            let qSpan = out.span
            k = n
            while k + 4 <= 2 * n {
                let iStart = k - n + 1
                var lo0: UInt64 = 0, hi0: UInt64 = 0
                var lo1: UInt64 = 0, hi1: UInt64 = 0
                var lo2: UInt64 = 0, hi2: UInt64 = 0
                var lo3: UInt64 = 0, hi3: UInt64 = 0
                if iStart < n {
                    let bOff = n - 1 - k + iStart
                    (lo0, hi0, lo1, hi1, lo2, hi2, lo3, hi3) = col4Span(qSpan.extracting(iStart..<n), revLimbsPad, bOff: bOff)
                }
                add128(&carryLo, &carryHi, lo0, hi0); let (s0, o0) = carryLo.addingReportingOverflow(prod[k]); carryLo = s0; if o0 { carryHi &+= 1 }; prod[k - n] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
                add128(&carryLo, &carryHi, lo1, hi1); let (s1, o1) = carryLo.addingReportingOverflow(prod[k + 1]); carryLo = s1; if o1 { carryHi &+= 1 }; prod[k - n + 1] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
                add128(&carryLo, &carryHi, lo2, hi2); let (s2, o2) = carryLo.addingReportingOverflow(prod[k + 2]); carryLo = s2; if o2 { carryHi &+= 1 }; prod[k - n + 2] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
                add128(&carryLo, &carryHi, lo3, hi3); let (s3, o3) = carryLo.addingReportingOverflow(prod[k + 3]); carryLo = s3; if o3 { carryHi &+= 1 }; prod[k - n + 3] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
                k += 4
            }
            while k < 2 * n {
                let (s0, o0) = carryLo.addingReportingOverflow(prod[k]); carryLo = s0; if o0 { carryHi &+= 1 }
                var i = k - n + 1, j = n - 1
                while i < n { addProd(&carryLo, &carryHi, qSpan[i], limbs[j]); i &+= 1; j &-= 1 }
                prod[k - n] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
                k += 1
            }
        }
        let top = carryLo &+ prod[2 * n]
        if top == 0 && prod[n - 1] < limbs[n - 1] {
            for i in 0..<n { out[i] = prod[i] }
            return
        }
        var borrow: UInt64 = 0
        for i in 0..<n {
            let df = prod[i] &- limbs[i] &- borrow
            let b = df >> 63
            out[i] = df &+ (b << R.shift)
            borrow = b
        }
        if top == 0 && borrow != 0 {
            for i in 0..<n { out[i] = prod[i] }
        }
    }

    @available(macOS 26.0, iOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
    private static func montSquareInline<let Cap: Int, let PadCap: Int, let ProdCap: Int, R: LimbRadix>(
        _ a: Span<UInt64>, _ limbs: Span<UInt64>, _ revLimbsPad: Span<UInt64>, _ n: Int, _ inv: UInt64,
        _ revBuf: inout InlineArray<PadCap, UInt64>, _ prodBuf: inout InlineArray<ProdCap, UInt64>, _ outBuf: inout InlineArray<Cap, UInt64>, radix _: R.Type
    ) {
        do {
            var revPad = revBuf.mutableSpan
            var prod = prodBuf.mutableSpan
            for i in 0..<n { revPad[3 + i] = a[n - 1 - i] }
            let bPad = revPad.span

            var carryLo: UInt64 = 0, carryHi: UInt64 = 0
            var k = 0
            while k + 4 <= 2 * n {
                let iStart = k < n ? 0 : (k - n + 1)
                let half = k >> 1
                var lo0: UInt64 = 0, hi0: UInt64 = 0
                var lo1: UInt64 = 0, hi1: UInt64 = 0
                var lo2: UInt64 = 0, hi2: UInt64 = 0
                var lo3: UInt64 = 0, hi3: UInt64 = 0
                if iStart < half {
                    let bOff = n - 1 - k + iStart
                    (lo0, hi0, lo1, hi1, lo2, hi2, lo3, hi3) = col4Span(a.extracting(iStart..<half), bPad, bOff: bOff)
                }
                if half < n {
                    let ah = a[half]
                    if half + 1 < n {
                        let ah1 = a[half + 1]
                        addProd(&lo1, &hi1, ah, ah1)
                        if half + 2 < n {
                            let ah2 = a[half + 2]
                            addProd(&lo2, &hi2, ah, ah2)
                            addProd(&lo3, &hi3, ah1, ah2)
                            if half + 3 < n { addProd(&lo3, &hi3, ah, a[half + 3]) }
                        }
                    }
                }
                add128(&carryLo, &carryHi, lo0 << 1, hi0 << 1 | lo0 >> 63)
                if half < n { let ah = a[half]; addProd(&carryLo, &carryHi, ah, ah) }
                prod[k] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift

                add128(&carryLo, &carryHi, lo1 << 1, hi1 << 1 | lo1 >> 63)
                prod[k + 1] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift

                add128(&carryLo, &carryHi, lo2 << 1, hi2 << 1 | lo2 >> 63)
                if half + 1 < n { let ah1 = a[half + 1]; addProd(&carryLo, &carryHi, ah1, ah1) }
                prod[k + 2] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift

                add128(&carryLo, &carryHi, lo3 << 1, hi3 << 1 | lo3 >> 63)
                prod[k + 3] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
                k += 4
            }
            while k < 2 * n {
                let start = k < n ? 0 : k - n + 1
                let half = k >> 1
                let end = (k & 1) == 0 ? half : half + 1
                var dlo: UInt64 = 0, dhi: UInt64 = 0
                if start < end {
                    var i = start, j = k - start
                    while i < end { addProd(&dlo, &dhi, a[i], a[j]); i &+= 1; j &-= 1 }
                }
                add128(&carryLo, &carryHi, dlo << 1, dhi << 1 | dlo >> 63)
                if (k & 1) == 0 && half < n { let ah = a[half]; addProd(&carryLo, &carryHi, ah, ah) }
                prod[k] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
                k += 1
            }
            prod[2 * n] = carryLo
        }
        montReduceInline(&prodBuf, limbs, revLimbsPad, n, inv, &outBuf, radix: R.self)
    }

    @available(macOS 26.0, iOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
    private static func montMulInline<let Cap: Int, let PadCap: Int, let ProdCap: Int, R: LimbRadix>(
        _ a: Span<UInt64>, _ b: Span<UInt64>, _ limbs: Span<UInt64>, _ revLimbsPad: Span<UInt64>, _ n: Int, _ inv: UInt64,
        _ revBuf: inout InlineArray<PadCap, UInt64>, _ prodBuf: inout InlineArray<ProdCap, UInt64>, _ outBuf: inout InlineArray<Cap, UInt64>, radix _: R.Type
    ) {
        do {
            var revPad = revBuf.mutableSpan
            var prod = prodBuf.mutableSpan
            for i in 0..<n { revPad[3 + i] = b[n - 1 - i] }
            let bPad = revPad.span

            var carryLo: UInt64 = 0, carryHi: UInt64 = 0
            var k = 0
            while k + 4 <= 2 * n {
                let iStart = k < n ? 0 : (k - n + 1)
                let iEnd = min(n, k + 4)
                let bOff = n - 1 - k + iStart
                let (lo0, hi0, lo1, hi1, lo2, hi2, lo3, hi3) = col4Span(a.extracting(iStart..<iEnd), bPad, bOff: bOff)
                add128(&carryLo, &carryHi, lo0, hi0); prod[k] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
                add128(&carryLo, &carryHi, lo1, hi1); prod[k + 1] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
                add128(&carryLo, &carryHi, lo2, hi2); prod[k + 2] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
                add128(&carryLo, &carryHi, lo3, hi3); prod[k + 3] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
                k += 4
            }
            while k < 2 * n {
                let start = k < n ? 0 : k - n + 1
                let end = k < n ? k + 1 : n
                var i = start, j = k - start
                while i < end { addProd(&carryLo, &carryHi, a[i], b[j]); i &+= 1; j &-= 1 }
                prod[k] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
                k += 1
            }
            prod[2 * n] = carryLo
        }
        montReduceInline(&prodBuf, limbs, revLimbsPad, n, inv, &outBuf, radix: R.self)
    }

    @available(macOS 26.0, iOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
    private static func verifyInlineDense<let Cap: Int, let PadCap: Int, let ProdCap: Int, R: LimbRadix>(
        _ base: Span<UInt64>, _ value: Span<UInt64>, _ limbs: Span<UInt64>, _ revLimbsPad: Span<UInt64>, _ n: Int, _ inv: UInt64,
        _ halfExp: UInt64, _ revBuf: inout InlineArray<PadCap, UInt64>, _ prodBuf: inout InlineArray<ProdCap, UInt64>,
        _ accBuf: inout InlineArray<Cap, UInt64>, _ tmpBuf: inout InlineArray<Cap, UInt64>, size: Int, digest: [UInt8], radix _: R.Type
    ) -> Bool {
        var table: [[UInt64]] = []
        table.reserveCapacity(8)
        var t0 = [UInt64](repeating: 0, count: n)
        for i in 0..<n { t0[i] = base[i] }
        table.append(t0)
        var baseSqBuf = InlineArray<Cap, UInt64>(repeating: 0)
        montSquareInline(base, limbs, revLimbsPad, n, inv, &revBuf, &prodBuf, &baseSqBuf, radix: R.self)
        for idx in 1..<8 {
            let prev = table[idx - 1]
            montMulInline(prev.span, baseSqBuf.span, limbs, revLimbsPad, n, inv, &revBuf, &prodBuf, &tmpBuf, radix: R.self)
            var next = [UInt64](repeating: 0, count: n)
            for i in 0..<n { next[i] = tmpBuf[i] }
            table.append(next)
        }
        var inAcc = true
        var bit = 63 - halfExp.leadingZeroBitCount
        var first = true
        while bit >= 0 {
            if (halfExp >> UInt64(bit)) & 1 == 0 {
                if inAcc {
                    montSquareInline(accBuf.span, limbs, revLimbsPad, n, inv, &revBuf, &prodBuf, &tmpBuf, radix: R.self)
                } else {
                    montSquareInline(tmpBuf.span, limbs, revLimbsPad, n, inv, &revBuf, &prodBuf, &accBuf, radix: R.self)
                }
                inAcc.toggle()
                bit -= 1
            } else {
                var winLen = 1, winVal = 1
                let maxLen = min(4, bit + 1)
                var curVal = 1
                for l in 2...maxLen {
                    curVal = (curVal << 1) | Int((halfExp >> UInt64(bit - l + 1)) & 1)
                    if curVal & 1 == 1 { winLen = l; winVal = curVal }
                }
                let entry = table[winVal >> 1]
                if first {
                    for i in 0..<n { accBuf[i] = entry[i] }
                    inAcc = true
                    first = false
                } else {
                    for _ in 0..<winLen {
                        if inAcc {
                            montSquareInline(accBuf.span, limbs, revLimbsPad, n, inv, &revBuf, &prodBuf, &tmpBuf, radix: R.self)
                        } else {
                            montSquareInline(tmpBuf.span, limbs, revLimbsPad, n, inv, &revBuf, &prodBuf, &accBuf, radix: R.self)
                        }
                        inAcc.toggle()
                    }
                    if inAcc {
                        montMulInline(accBuf.span, entry.span, limbs, revLimbsPad, n, inv, &revBuf, &prodBuf, &tmpBuf, radix: R.self)
                    } else {
                        montMulInline(tmpBuf.span, entry.span, limbs, revLimbsPad, n, inv, &revBuf, &prodBuf, &accBuf, radix: R.self)
                    }
                    inAcc.toggle()
                }
                bit -= winLen
            }
        }
        if inAcc {
            montSquareInline(accBuf.span, limbs, revLimbsPad, n, inv, &revBuf, &prodBuf, &tmpBuf, radix: R.self)
            montMulInline(tmpBuf.span, value, limbs, revLimbsPad, n, inv, &revBuf, &prodBuf, &accBuf, radix: R.self)
            return matchesExpectedSpan(accBuf.span, count: n, size: size, digest: digest, radix: R.self)
        } else {
            montSquareInline(tmpBuf.span, limbs, revLimbsPad, n, inv, &revBuf, &prodBuf, &accBuf, radix: R.self)
            montMulInline(accBuf.span, value, limbs, revLimbsPad, n, inv, &revBuf, &prodBuf, &tmpBuf, radix: R.self)
            return matchesExpectedSpan(tmpBuf.span, count: n, size: size, digest: digest, radix: R.self)
        }
    }

    @available(macOS 26.0, iOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
    private static func verifyInline<let Cap: Int, let PadCap: Int, let ProdCap: Int, R: LimbRadix>(
        _ signature: ArraySlice<UInt8>, digest: [UInt8], modulus: ArraySlice<UInt8>, exponent: ArraySlice<UInt8>,
        spec _: InlineSpec<Cap, PadCap, ProdCap>.Type, radix _: R.Type
    ) -> Bool {
        let size = modulus.count
        guard (128...1024).contains(size), size > 128 || modulus[modulus.startIndex] >= 0x80,
              signature.count == size, digest.count == 32, hasNonZeroTopWord(modulus),
              let exp = loadExponent(exponent) else { return false }
        let n = (size * 8 + R.bits - 1) / R.bits
        var limbsBuf = InlineArray<Cap, UInt64>(repeating: 0)
        var valueBuf = InlineArray<Cap, UInt64>(repeating: 0)
        do {
            var m = limbsBuf.mutableSpan
            loadRadixSpan(modulus, count: n, into: &m, radix: R.self)
        }
        guard limbsBuf[0] & 1 == 1 else { return false }
        do {
            var v = valueBuf.mutableSpan
            loadRadixSpan(signature, count: n, into: &v, radix: R.self)
        }
        guard lessSpan(valueBuf.span, limbsBuf.span, count: n) else { return false }
        var revLimbsPad = InlineArray<PadCap, UInt64>(repeating: 0)
        for i in 0..<n { revLimbsPad[3 + i] = limbsBuf[n - 1 - i] }
        let inv = montInverse(limbsBuf[0], radix: R.self)

        var accBuf = InlineArray<Cap, UInt64>(repeating: 0)
        var tmpBuf = InlineArray<Cap, UInt64>(repeating: 0)
        var revBuf = InlineArray<PadCap, UInt64>(repeating: 0)
        var prodBuf = InlineArray<ProdCap, UInt64>(repeating: 0)
        shiftedBlocked4Inline(valueBuf.span, limbsBuf.span, n, into: &accBuf, radix: R.self)

        let halfExp = exp >> 1
        if halfExp & (halfExp &- 1) == 0 {
            var steps = halfExp.trailingZeroBitCount + 1
            var inAcc = true
            while steps > 0 {
                if inAcc {
                    montSquareInline(accBuf.span, limbsBuf.span, revLimbsPad.span, n, inv, &revBuf, &prodBuf, &tmpBuf, radix: R.self)
                } else {
                    montSquareInline(tmpBuf.span, limbsBuf.span, revLimbsPad.span, n, inv, &revBuf, &prodBuf, &accBuf, radix: R.self)
                }
                inAcc.toggle()
                steps -= 1
            }
            if inAcc {
                montMulInline(accBuf.span, valueBuf.span, limbsBuf.span, revLimbsPad.span, n, inv, &revBuf, &prodBuf, &tmpBuf, radix: R.self)
                return matchesExpectedSpan(tmpBuf.span, count: n, size: size, digest: digest, radix: R.self)
            } else {
                montMulInline(tmpBuf.span, valueBuf.span, limbsBuf.span, revLimbsPad.span, n, inv, &revBuf, &prodBuf, &accBuf, radix: R.self)
                return matchesExpectedSpan(accBuf.span, count: n, size: size, digest: digest, radix: R.self)
            }
        }
        if halfExp.nonzeroBitCount <= 4 {
            var baseBuf = InlineArray<Cap, UInt64>(repeating: 0)
            for i in 0..<n { baseBuf[i] = accBuf[i] }
            var inAcc = true
            var bit = 63 - halfExp.leadingZeroBitCount - 1
            while bit >= 0 {
                if inAcc {
                    montSquareInline(accBuf.span, limbsBuf.span, revLimbsPad.span, n, inv, &revBuf, &prodBuf, &tmpBuf, radix: R.self)
                } else {
                    montSquareInline(tmpBuf.span, limbsBuf.span, revLimbsPad.span, n, inv, &revBuf, &prodBuf, &accBuf, radix: R.self)
                }
                inAcc.toggle()
                if (halfExp >> UInt64(bit)) & 1 != 0 {
                    if inAcc {
                        montMulInline(accBuf.span, baseBuf.span, limbsBuf.span, revLimbsPad.span, n, inv, &revBuf, &prodBuf, &tmpBuf, radix: R.self)
                    } else {
                        montMulInline(tmpBuf.span, baseBuf.span, limbsBuf.span, revLimbsPad.span, n, inv, &revBuf, &prodBuf, &accBuf, radix: R.self)
                    }
                    inAcc.toggle()
                }
                bit -= 1
            }
            if inAcc {
                montSquareInline(accBuf.span, limbsBuf.span, revLimbsPad.span, n, inv, &revBuf, &prodBuf, &tmpBuf, radix: R.self)
                montMulInline(tmpBuf.span, valueBuf.span, limbsBuf.span, revLimbsPad.span, n, inv, &revBuf, &prodBuf, &accBuf, radix: R.self)
                return matchesExpectedSpan(accBuf.span, count: n, size: size, digest: digest, radix: R.self)
            } else {
                montSquareInline(tmpBuf.span, limbsBuf.span, revLimbsPad.span, n, inv, &revBuf, &prodBuf, &accBuf, radix: R.self)
                montMulInline(accBuf.span, valueBuf.span, limbsBuf.span, revLimbsPad.span, n, inv, &revBuf, &prodBuf, &tmpBuf, radix: R.self)
                return matchesExpectedSpan(tmpBuf.span, count: n, size: size, digest: digest, radix: R.self)
            }
        }
        var baseBuf = InlineArray<Cap, UInt64>(repeating: 0)
        for i in 0..<n { baseBuf[i] = accBuf[i] }
        return verifyInlineDense(baseBuf.span, valueBuf.span, limbsBuf.span, revLimbsPad.span, n, inv, halfExp, &revBuf, &prodBuf, &accBuf, &tmpBuf, size: size, digest: digest, radix: R.self)
    }
    #endif

    @inline(__always)
    private static func col4Array(_ a: [UInt64], _ aOff: Int, _ bPad: [UInt64], _ bOff: Int, _ len: Int) -> (UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64) {
        var lo0: UInt64 = 0, hi0: UInt64 = 0
        var lo1: UInt64 = 0, hi1: UInt64 = 0
        var lo2: UInt64 = 0, hi2: UInt64 = 0
        var lo3: UInt64 = 0, hi3: UInt64 = 0
        var b0 = bPad[bOff]
        var b1 = bPad[bOff + 1]
        var b2 = bPad[bOff + 2]
        let bTailOff = bOff + 3
        for t in 0..<len {
            let ai = a[aOff + t]
            let b3 = bPad[bTailOff + t]
            addProd(&lo0, &hi0, ai, b3)
            addProd(&lo1, &hi1, ai, b2)
            addProd(&lo2, &hi2, ai, b1)
            addProd(&lo3, &hi3, ai, b0)
            b0 = b1; b1 = b2; b2 = b3
        }
        return (lo0, hi0, lo1, hi1, lo2, hi2, lo3, hi3)
    }

    private static func shiftedBlocked4Array<R: LimbRadix>(_ value: [UInt64], _ limbs: [UInt64], radix _: R.Type) -> [UInt64] {
        let n = limbs.count
        var mLen = n
        while mLen > 1 && limbs[mLen - 1] == 0 { mLen -= 1 }
        var rest = value
        var tm0 = limbs[mLen - 5] &+ 1
        var tm1 = limbs[mLen - 4] &+ (tm0 >> R.shift); tm0 &= R.mask
        var tm2 = limbs[mLen - 3] &+ (tm1 >> R.shift); tm1 &= R.mask
        var tm3 = limbs[mLen - 2] &+ (tm2 >> R.shift); tm2 &= R.mask
        var tm4 = limbs[mLen - 1] &+ (tm3 >> R.shift); tm3 &= R.mask
        let overflowTop = (tm4 >> R.shift) != 0
        if overflowTop { tm4 &= R.mask }

        let topLimb = limbs[mLen - 1]
        let s = UInt64(topLimb.leadingZeroBitCount)
        let dNorm: UInt64
        if s < R.shift { dNorm = (topLimb << s) | (limbs[mLen - 2] >> (R.shift &- s)) }
        else if s == R.shift { dNorm = (topLimb << R.shift) | limbs[mLen - 2] }
        else { let s3 = s &- R.shift; dNorm = (topLimb << s) | (limbs[mLen - 2] << s3) | (limbs[mLen - 3] >> (R.shift &- s3)) }
        let qInv: UInt64 = dNorm == .max ? 0 : (dNorm &+ 1).dividingFullWidth((~(dNorm &+ 1), .max)).quotient

        @inline(__always)
        func topRatio(_ w4: UInt64, _ w3: UInt64, _ w2: UInt64) -> UInt64 {
            let rH: UInt64
            if s < R.shift { rH = (w4 << s) | (w3 >> (R.shift &- s)) }
            else if s == R.shift { rH = (w4 << R.shift) | w3 }
            else { let s3 = s &- R.shift; rH = (w4 << s) | (w3 << s3) | (w2 >> (R.shift &- s3)) }
            let high = rH >> R.complement
            let low = rH << R.shift
            if dNorm == .max { return high }
            let (q1, q0) = qInv.multipliedFullWidth(by: high)
            let (_, c) = q0.addingReportingOverflow(low)
            return q1 &+ high &+ (c ? 1 : 0)
        }

        @inline(__always)
        func step5(_ r0: inout UInt64, _ r1: inout UInt64, _ r2: inout UInt64, _ r3: inout UInt64, _ r4: inout UInt64) -> UInt64 {
            var d = topRatio(r4, r3, r2)
            if d > R.mask { d = R.mask }
            var borrow: UInt64 = 0
            var prev: UInt64 = 0
            @inline(__always)
            func sub1(_ limb: UInt64, _ cur: UInt64) -> UInt64 {
                let p = d.multipliedFullWidth(by: limb)
                let sub = (p.low & R.mask) &+ borrow
                let diff = prev &- (sub & R.mask)
                let bOut = diff >> 63
                prev = cur
                borrow = ((p.high << R.complement) | (p.low >> R.shift)) &+ (sub >> R.shift) &+ bOut
                return diff &+ (bOut << R.shift)
            }
            r0 = sub1(tm0, r0); r1 = sub1(tm1, r1); r2 = sub1(tm2, r2); r3 = sub1(tm3, r3); r4 = sub1(tm4, r4)
            var extra = prev &- borrow
            while d < R.mask && (extra != 0 || r4 > tm4 || (r4 == tm4 && (r3 > tm3 || (r3 == tm3 && (r2 > tm2 || (r2 == tm2 && (r1 > tm1 || (r1 == tm1 && r0 >= tm0)))))))) {
                var sb: UInt64 = 0
                var df = r0 &- tm0; sb = df >> 63; r0 = df &+ (sb << R.shift)
                df = r1 &- tm1 &- sb; sb = df >> 63; r1 = df &+ (sb << R.shift)
                df = r2 &- tm2 &- sb; sb = df >> 63; r2 = df &+ (sb << R.shift)
                df = r3 &- tm3 &- sb; sb = df >> 63; r3 = df &+ (sb << R.shift)
                df = r4 &- tm4 &- sb; sb = df >> 63; r4 = df &+ (sb << R.shift)
                extra &-= sb
                d &+= 1
            }
            return d
        }

        @inline(__always)
        func reduceRest(_ extraIn: UInt64) {
            var extra = extraIn
            while extra != 0 || rest[mLen - 1] >= topLimb {
                if extra == 0 && rest[mLen - 1] == topLimb {
                    var isLess = false
                    var idx = mLen - 2
                    while idx >= 0 {
                        let rv = rest[idx], lv = limbs[idx]
                        if rv != lv { isLess = rv < lv; break }
                        idx -= 1
                    }
                    if isLess { break }
                }
                var sb: UInt64 = 0
                for idx in 0..<mLen {
                    let df = rest[idx] &- limbs[idx] &- sb
                    let b = df >> 63
                    rest[idx] = df &+ (b << R.shift)
                    sb = b
                }
                extra &-= sb
            }
        }

        var remaining = n
        if !overflowTop && mLen >= 5 {
            while remaining >= 4 {
                var tr0 = rest[mLen - 5], tr1 = rest[mLen - 4], tr2 = rest[mLen - 3], tr3 = rest[mLen - 2], tr4 = rest[mLen - 1]
                let d3 = step5(&tr0, &tr1, &tr2, &tr3, &tr4)
                let d2 = step5(&tr0, &tr1, &tr2, &tr3, &tr4)
                let d1 = step5(&tr0, &tr1, &tr2, &tr3, &tr4)
                let d0 = step5(&tr0, &tr1, &tr2, &tr3, &tr4)

                var m0: UInt64 = 0, m1: UInt64 = 0, m2: UInt64 = 0
                var r0: UInt64 = 0, r1: UInt64 = 0, r2: UInt64 = 0, r3: UInt64 = 0
                var cLo: UInt64 = 0, cHi: UInt64 = 0
                var subBorrow: UInt64 = 0
                for j in 0..<mLen {
                    let m3 = limbs[j]
                    let p0 = d0.multipliedFullWidth(by: m3)
                    let p1 = d1.multipliedFullWidth(by: m2)
                    let p2 = d2.multipliedFullWidth(by: m1)
                    let p3 = d3.multipliedFullWidth(by: m0)

                    let (s01, o01) = p0.low.addingReportingOverflow(p1.low)
                    let h01 = p0.high &+ p1.high &+ (o01 ? 1 : 0)
                    let (s23, o23) = p2.low.addingReportingOverflow(p3.low)
                    let h23 = p2.high &+ p3.high &+ (o23 ? 1 : 0)
                    let (st, ot) = s01.addingReportingOverflow(s23)
                    let ht = h01 &+ h23 &+ (ot ? 1 : 0)
                    let (lo, ol) = cLo.addingReportingOverflow(st)
                    let hi = cHi &+ ht &+ (ol ? 1 : 0)

                    let prodJ = lo & R.mask
                    cLo = (hi << R.complement) | (lo >> R.shift)
                    cHi = hi >> R.shift

                    let rVal = r0
                    r0 = r1; r1 = r2; r2 = r3; r3 = rest[j]
                    let df = rVal &- prodJ &- subBorrow
                    let b = df >> 63
                    rest[j] = df &+ (b << R.shift)
                    subBorrow = b

                    m0 = m1; m1 = m2; m2 = m3
                }
                var pTailLo = cLo, pTailHi = cHi
                addProd(&pTailLo, &pTailHi, d1, m2)
                addProd(&pTailLo, &pTailHi, d2, m1)
                addProd(&pTailLo, &pTailHi, d3, m0)
                let df0 = r0 &- (pTailLo & R.mask) &- subBorrow
                let b0 = df0 >> 63
                reduceRest(df0 &+ (b0 << R.shift))
                remaining -= 4
            }
        }
        while remaining > 0 {
            let digit = topRatio(rest[mLen - 1], rest[mLen - 2], rest[mLen - 3])
            var borrow: UInt64 = 0
            var previous: UInt64 = 0
            for index in 0..<mLen {
                let p = digit.multipliedFullWidth(by: limbs[index])
                let sub = (p.low & R.mask) &+ borrow
                let prev = previous
                previous = rest[index]
                let diff = prev &- (sub & R.mask)
                let bOut = diff >> 63
                rest[index] = diff &+ (bOut << R.shift)
                borrow = ((p.high << R.complement) | (p.low >> R.shift)) &+ (sub >> R.shift) &+ bOut
            }
            reduceRest(previous &- borrow)
            remaining -= 1
        }
        return rest
    }

    @inline(__always)
    private static func montReduceArray<R: LimbRadix>(_ prod: inout [UInt64], _ limbs: [UInt64], _ revLimbsPad: [UInt64], _ inv: UInt64,
                                                      _ out: inout [UInt64], radix _: R.Type) {
        let n = limbs.count
        let m0 = limbs[0], m1 = limbs[1], m2 = limbs[2], m3 = limbs[3]
        var carryLo: UInt64 = 0, carryHi: UInt64 = 0
        var k = 0
        while k + 4 <= n {
            var lo0: UInt64 = 0, hi0: UInt64 = 0
            var lo1: UInt64 = 0, hi1: UInt64 = 0
            var lo2: UInt64 = 0, hi2: UInt64 = 0
            var lo3: UInt64 = 0, hi3: UInt64 = 0
            if k > 0 {
                let bOff = n - 1 - k
                (lo0, hi0, lo1, hi1, lo2, hi2, lo3, hi3) = col4Array(out, 0, revLimbsPad, bOff, k)
            }
            add128(&carryLo, &carryHi, lo0, hi0); let (s0, o0) = carryLo.addingReportingOverflow(prod[k]); carryLo = s0; if o0 { carryHi &+= 1 }
            let q0 = (carryLo &* inv) & R.mask; addProd(&carryLo, &carryHi, q0, m0); carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift

            add128(&carryLo, &carryHi, lo1, hi1); let (s1, o1) = carryLo.addingReportingOverflow(prod[k + 1]); carryLo = s1; if o1 { carryHi &+= 1 }
            addProd(&carryLo, &carryHi, q0, m1); let q1 = (carryLo &* inv) & R.mask; addProd(&carryLo, &carryHi, q1, m0); carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift

            add128(&carryLo, &carryHi, lo2, hi2); let (s2, o2) = carryLo.addingReportingOverflow(prod[k + 2]); carryLo = s2; if o2 { carryHi &+= 1 }
            addProd(&carryLo, &carryHi, q0, m2); addProd(&carryLo, &carryHi, q1, m1); let q2 = (carryLo &* inv) & R.mask; addProd(&carryLo, &carryHi, q2, m0); carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift

            add128(&carryLo, &carryHi, lo3, hi3); let (s3, o3) = carryLo.addingReportingOverflow(prod[k + 3]); carryLo = s3; if o3 { carryHi &+= 1 }
            addProd(&carryLo, &carryHi, q0, m3); addProd(&carryLo, &carryHi, q1, m2); addProd(&carryLo, &carryHi, q2, m1); let q3 = (carryLo &* inv) & R.mask; addProd(&carryLo, &carryHi, q3, m0); carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift

            out[k] = q0; out[k + 1] = q1; out[k + 2] = q2; out[k + 3] = q3
            k += 4
        }
        let rem = n - k
        if rem > 0 {
            let bOff = n - 1 - k
            let (lo0, hi0, lo1, hi1, lo2, hi2, _, _) = col4Array(out, 0, revLimbsPad, bOff, k)
            add128(&carryLo, &carryHi, lo0, hi0); let (s0, o0) = carryLo.addingReportingOverflow(prod[k]); carryLo = s0; if o0 { carryHi &+= 1 }
            let q0 = (carryLo &* inv) & R.mask; out[k] = q0; addProd(&carryLo, &carryHi, q0, m0); carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
            if rem >= 2 {
                add128(&carryLo, &carryHi, lo1, hi1); let (s1, o1) = carryLo.addingReportingOverflow(prod[k + 1]); carryLo = s1; if o1 { carryHi &+= 1 }
                addProd(&carryLo, &carryHi, q0, m1); let q1 = (carryLo &* inv) & R.mask; out[k + 1] = q1; addProd(&carryLo, &carryHi, q1, m0); carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
                if rem == 3 {
                    add128(&carryLo, &carryHi, lo2, hi2); let (s2, o2) = carryLo.addingReportingOverflow(prod[k + 2]); carryLo = s2; if o2 { carryHi &+= 1 }
                    addProd(&carryLo, &carryHi, q0, m2); addProd(&carryLo, &carryHi, q1, m1); let q2 = (carryLo &* inv) & R.mask; out[k + 2] = q2; addProd(&carryLo, &carryHi, q2, m0); carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
                }
            }
        }
        k = n
        while k + 4 <= 2 * n {
            let iStart = k - n + 1
            var lo0: UInt64 = 0, hi0: UInt64 = 0
            var lo1: UInt64 = 0, hi1: UInt64 = 0
            var lo2: UInt64 = 0, hi2: UInt64 = 0
            var lo3: UInt64 = 0, hi3: UInt64 = 0
            if iStart < n {
                let bOff = n - 1 - k + iStart
                (lo0, hi0, lo1, hi1, lo2, hi2, lo3, hi3) = col4Array(out, iStart, revLimbsPad, bOff, n - iStart)
            }
            add128(&carryLo, &carryHi, lo0, hi0); let (s0, o0) = carryLo.addingReportingOverflow(prod[k]); carryLo = s0; if o0 { carryHi &+= 1 }; prod[k - n] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
            add128(&carryLo, &carryHi, lo1, hi1); let (s1, o1) = carryLo.addingReportingOverflow(prod[k + 1]); carryLo = s1; if o1 { carryHi &+= 1 }; prod[k - n + 1] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
            add128(&carryLo, &carryHi, lo2, hi2); let (s2, o2) = carryLo.addingReportingOverflow(prod[k + 2]); carryLo = s2; if o2 { carryHi &+= 1 }; prod[k - n + 2] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
            add128(&carryLo, &carryHi, lo3, hi3); let (s3, o3) = carryLo.addingReportingOverflow(prod[k + 3]); carryLo = s3; if o3 { carryHi &+= 1 }; prod[k - n + 3] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
            k += 4
        }
        while k < 2 * n {
            let (s0, o0) = carryLo.addingReportingOverflow(prod[k]); carryLo = s0; if o0 { carryHi &+= 1 }
            var i = k - n + 1, j = n - 1
            while i < n { addProd(&carryLo, &carryHi, out[i], limbs[j]); i &+= 1; j &-= 1 }
            prod[k - n] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
            k += 1
        }
        let top = carryLo &+ prod[2 * n]
        if top == 0 && prod[n - 1] < limbs[n - 1] {
            for i in 0..<n { out[i] = prod[i] }
            return
        }
        var borrow: UInt64 = 0
        for i in 0..<n {
            let df = prod[i] &- limbs[i] &- borrow
            let b = df >> 63
            out[i] = df &+ (b << R.shift)
            borrow = b
        }
        if top == 0 && borrow != 0 {
            for i in 0..<n { out[i] = prod[i] }
        }
    }

    private static func montSquareArray<R: LimbRadix>(_ a: [UInt64], _ limbs: [UInt64], _ revLimbsPad: [UInt64], _ inv: UInt64,
                                                      _ revPad: inout [UInt64], _ prod: inout [UInt64], _ out: inout [UInt64], radix _: R.Type) {
        let n = limbs.count
        for i in 0..<n { revPad[3 + i] = a[n - 1 - i] }

        var carryLo: UInt64 = 0, carryHi: UInt64 = 0
        var k = 0
        while k + 4 <= 2 * n {
            let iStart = k < n ? 0 : (k - n + 1)
            let half = k >> 1
            var lo0: UInt64 = 0, hi0: UInt64 = 0
            var lo1: UInt64 = 0, hi1: UInt64 = 0
            var lo2: UInt64 = 0, hi2: UInt64 = 0
            var lo3: UInt64 = 0, hi3: UInt64 = 0
            if iStart < half {
                let bOff = n - 1 - k + iStart
                (lo0, hi0, lo1, hi1, lo2, hi2, lo3, hi3) = col4Array(a, iStart, revPad, bOff, half - iStart)
            }
            if half < n {
                let ah = a[half]
                if half + 1 < n {
                    let ah1 = a[half + 1]
                    addProd(&lo1, &hi1, ah, ah1)
                    if half + 2 < n {
                        let ah2 = a[half + 2]
                        addProd(&lo2, &hi2, ah, ah2)
                        addProd(&lo3, &hi3, ah1, ah2)
                        if half + 3 < n { addProd(&lo3, &hi3, ah, a[half + 3]) }
                    }
                }
            }
            add128(&carryLo, &carryHi, lo0 << 1, hi0 << 1 | lo0 >> 63)
            if half < n { let ah = a[half]; addProd(&carryLo, &carryHi, ah, ah) }
            prod[k] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift

            add128(&carryLo, &carryHi, lo1 << 1, hi1 << 1 | lo1 >> 63)
            prod[k + 1] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift

            add128(&carryLo, &carryHi, lo2 << 1, hi2 << 1 | lo2 >> 63)
            if half + 1 < n { let ah1 = a[half + 1]; addProd(&carryLo, &carryHi, ah1, ah1) }
            prod[k + 2] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift

            add128(&carryLo, &carryHi, lo3 << 1, hi3 << 1 | lo3 >> 63)
            prod[k + 3] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
            k += 4
        }
        while k < 2 * n {
            let start = k < n ? 0 : k - n + 1
            let half = k >> 1
            let end = (k & 1) == 0 ? half : half + 1
            var dlo: UInt64 = 0, dhi: UInt64 = 0
            if start < end {
                var i = start, j = k - start
                while i < end { addProd(&dlo, &dhi, a[i], a[j]); i &+= 1; j &-= 1 }
            }
            add128(&carryLo, &carryHi, dlo << 1, dhi << 1 | dlo >> 63)
            if (k & 1) == 0 && half < n { let ah = a[half]; addProd(&carryLo, &carryHi, ah, ah) }
            prod[k] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
            k += 1
        }
        prod[2 * n] = carryLo
        montReduceArray(&prod, limbs, revLimbsPad, inv, &out, radix: R.self)
    }

    private static func montMulArray<R: LimbRadix>(_ a: [UInt64], _ b: [UInt64], _ limbs: [UInt64], _ revLimbsPad: [UInt64], _ inv: UInt64,
                                                   _ revPad: inout [UInt64], _ prod: inout [UInt64], _ out: inout [UInt64], radix _: R.Type) {
        let n = limbs.count
        for i in 0..<n { revPad[3 + i] = b[n - 1 - i] }

        var carryLo: UInt64 = 0, carryHi: UInt64 = 0
        var k = 0
        while k + 4 <= 2 * n {
            let iStart = k < n ? 0 : (k - n + 1)
            let iEnd = min(n, k + 4)
            let bOff = n - 1 - k + iStart
            let (lo0, hi0, lo1, hi1, lo2, hi2, lo3, hi3) = col4Array(a, iStart, revPad, bOff, iEnd - iStart)
            add128(&carryLo, &carryHi, lo0, hi0); prod[k] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
            add128(&carryLo, &carryHi, lo1, hi1); prod[k + 1] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
            add128(&carryLo, &carryHi, lo2, hi2); prod[k + 2] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
            add128(&carryLo, &carryHi, lo3, hi3); prod[k + 3] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
            k += 4
        }
        while k < 2 * n {
            let start = k < n ? 0 : k - n + 1
            let end = k < n ? k + 1 : n
            var i = start, j = k - start
            while i < end { addProd(&carryLo, &carryHi, a[i], b[j]); i &+= 1; j &-= 1 }
            prod[k] = carryLo & R.mask; carryLo = carryHi << R.complement | carryLo >> R.shift; carryHi >>= R.shift
            k += 1
        }
        prod[2 * n] = carryLo
        montReduceArray(&prod, limbs, revLimbsPad, inv, &out, radix: R.self)
    }

    private static func verifyArray<R: LimbRadix>(_ signature: ArraySlice<UInt8>, digest: [UInt8], modulus: ArraySlice<UInt8>, exponent: ArraySlice<UInt8>, radix _: R.Type) -> Bool {
        let size = modulus.count
        guard (128...1024).contains(size), size > 128 || modulus[modulus.startIndex] >= 0x80,
              signature.count == size, digest.count == 32, hasNonZeroTopWord(modulus),
              let exp = loadExponent(exponent) else { return false }
        let n = (size * 8 + R.bits - 1) / R.bits
        let limbs = loadRadixArray(modulus, count: n, radix: R.self)
        guard limbs[0] & 1 == 1 else { return false }
        let value = loadRadixArray(signature, count: n, radix: R.self)
        guard lessArray(value, limbs) else { return false }
        var revLimbsPad = [UInt64](repeating: 0, count: n + 6)
        for i in 0..<n { revLimbsPad[3 + i] = limbs[n - 1 - i] }
        let inv = montInverse(limbs[0], radix: R.self)
        var acc = shiftedBlocked4Array(value, limbs, radix: R.self)
        var tmp = [UInt64](repeating: 0, count: n)
        var revBuf = [UInt64](repeating: 0, count: n + 6)
        var prod = [UInt64](repeating: 0, count: 2 * n + 1)

        let halfExp = exp >> 1
        if halfExp & (halfExp &- 1) == 0 {
            var steps = halfExp.trailingZeroBitCount + 1
            while steps > 0 {
                montSquareArray(acc, limbs, revLimbsPad, inv, &revBuf, &prod, &tmp, radix: R.self)
                swap(&acc, &tmp)
                steps -= 1
            }
        } else if halfExp.nonzeroBitCount <= 4 {
            let base = acc
            var bit = 63 - halfExp.leadingZeroBitCount - 1
            while bit >= 0 {
                montSquareArray(acc, limbs, revLimbsPad, inv, &revBuf, &prod, &tmp, radix: R.self)
                swap(&acc, &tmp)
                if (halfExp >> UInt64(bit)) & 1 != 0 {
                    montMulArray(acc, base, limbs, revLimbsPad, inv, &revBuf, &prod, &tmp, radix: R.self)
                    swap(&acc, &tmp)
                }
                bit -= 1
            }
            montSquareArray(acc, limbs, revLimbsPad, inv, &revBuf, &prod, &tmp, radix: R.self)
            swap(&acc, &tmp)
        } else {
            let base = acc
            var table: [[UInt64]] = []
            table.reserveCapacity(8)
            table.append(base)
            var baseSq = [UInt64](repeating: 0, count: n)
            montSquareArray(base, limbs, revLimbsPad, inv, &revBuf, &prod, &baseSq, radix: R.self)
            for idx in 1..<8 {
                var next = [UInt64](repeating: 0, count: n)
                montMulArray(table[idx - 1], baseSq, limbs, revLimbsPad, inv, &revBuf, &prod, &next, radix: R.self)
                table.append(next)
            }
            var bit = 63 - halfExp.leadingZeroBitCount
            var first = true
            while bit >= 0 {
                if (halfExp >> UInt64(bit)) & 1 == 0 {
                    montSquareArray(acc, limbs, revLimbsPad, inv, &revBuf, &prod, &tmp, radix: R.self)
                    swap(&acc, &tmp)
                    bit -= 1
                } else {
                    var winLen = 1, winVal = 1
                    let maxLen = min(4, bit + 1)
                    var curVal = 1
                    for l in 2...maxLen {
                        curVal = (curVal << 1) | Int((halfExp >> UInt64(bit - l + 1)) & 1)
                        if curVal & 1 == 1 { winLen = l; winVal = curVal }
                    }
                    if first {
                        let entry = table[winVal >> 1]
                        for i in 0..<n { acc[i] = entry[i] }
                        first = false
                    } else {
                        for _ in 0..<winLen {
                            montSquareArray(acc, limbs, revLimbsPad, inv, &revBuf, &prod, &tmp, radix: R.self)
                            swap(&acc, &tmp)
                        }
                        montMulArray(acc, table[winVal >> 1], limbs, revLimbsPad, inv, &revBuf, &prod, &tmp, radix: R.self)
                        swap(&acc, &tmp)
                    }
                    bit -= winLen
                }
            }
            montSquareArray(acc, limbs, revLimbsPad, inv, &revBuf, &prod, &tmp, radix: R.self)
            swap(&acc, &tmp)
        }
        montMulArray(acc, value, limbs, revLimbsPad, inv, &revBuf, &prod, &tmp, radix: R.self)
        return matchesExpectedArray(tmp, size: size, digest: digest, radix: R.self)
    }
}

enum SignatureCurve {
    case p256, p384, p521

    private static let oidP256: [UInt8] = [0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07]
    private static let oidP384: [UInt8] = [0x2b, 0x81, 0x04, 0x00, 0x22]
    private static let oidP521: [UInt8] = [0x2b, 0x81, 0x04, 0x00, 0x23]

    static func named(_ identifier: [UInt8]) -> SignatureCurve? {
        named(identifier, range: 0..<identifier.count)
    }

    static func named(_ bytes: [UInt8], range: Range<Int>) -> SignatureCurve? {
        if LoomCMSSignerExtractor.matches(bytes, range, oidP256) { return .p256 }
        if LoomCMSSignerExtractor.matches(bytes, range, oidP384) { return .p384 }
        if LoomCMSSignerExtractor.matches(bytes, range, oidP521) { return .p521 }
        return nil
    }

    func verify(r: [UInt8], s: [UInt8], digest: [UInt8], point: [UInt8]) -> Bool {
        verify(r: r[...], s: s[...], digest: digest, point: point[...])
    }

    func verify(r: ArraySlice<UInt8>, s: ArraySlice<UInt8>, digest: [UInt8], point: ArraySlice<UInt8>) -> Bool {
        switch self {
        case .p256: return group256?.verify(r: r, s: s, digest: digest, point: point) ?? false
        case .p384: return group384?.verify(r: r, s: s, digest: digest, point: point) ?? false
        case .p521: return group521?.verify(r: r, s: s, digest: digest, point: point) ?? false
        }
    }
}

private let group256 = CurveGroup<P256Field>(
    size: 32,
    order: [0xf3b9_cac2_fc63_2551, 0xbce6_faad_a717_9e84, 0xffff_ffff_ffff_ffff, 0xffff_ffff_0000_0000],
    b: [0x3bce_3c3e_27d2_604b, 0x651d_06b0_cc53_b0f6, 0xb3eb_bd55_7698_86bc, 0x5ac6_35d8_aa3a_93e7],
    x: [0xf4a1_3945_d898_c296, 0x7703_7d81_2deb_33a0, 0xf8bc_e6e5_63a4_40f2, 0x6b17_d1f2_e12c_4247],
    y: [0xcbb6_4068_37bf_51f5, 0x2bce_3357_6b31_5ece, 0x8ee7_eb4a_7c0f_9e16, 0x4fe3_42e2_fe1a_7f9b])
private let group384 = CurveGroup<P384Field>(
    size: 48,
    order: [0xecec_196a_ccc5_2973, 0x581a_0db2_48b0_a77a, 0xc763_4d81_f437_2ddf] + [UInt64](repeating: .max, count: 3),
    b: [0x2a85_c8ed_d3ec_2aef, 0xc656_398d_8a2e_d19d, 0x0314_088f_5013_875a, 0x181d_9c6e_fe81_4112, 0x988e_056b_e3f8_2d19, 0xb331_2fa7_e23e_e7e4],
    x: [0x3a54_5e38_7276_0ab7, 0x5502_f25d_bf55_296c, 0x59f7_41e0_8254_2a38, 0x6e1d_3b62_8ba7_9b98, 0x8eb1_c71e_f320_ad74, 0xaa87_ca22_be8b_0537],
    y: [0x7a43_1d7c_90ea_0e5f, 0x0a60_b1ce_1d7e_819d, 0xe9da_3113_b5f0_b8c0, 0xf8f4_1dbd_289a_147c, 0x5d9e_98bf_9292_dc29, 0x3617_de4a_9626_2c6f])
private let group521 = CurveGroup<P521Field>(
    size: 66,
    order: [0xbb6f_b71e_9138_6409, 0x3bb5_c9b8_899c_47ae, 0x7fcc_0148_f709_a5d0, 0x5186_8783_bf2f_966b, 0xffff_ffff_ffff_fffa, .max, .max, .max, 0x1ff],
    b: [0xef45_1fd4_6b50_3f00, 0x3573_df88_3d2c_34f1, 0x1652_c0bd_3bb1_bf07, 0x5619_3951_ec7e_937b, 0xb8b4_8991_8ef1_09e1, 0xa2da_725b_99b3_15f3,
        0x929a_21a0_b685_40ee, 0x953e_b961_8e1c_9a1f, 0x51],
    x: [0xf97e_7e31_c2e5_bd66, 0x3348_b3c1_856a_429b, 0xfe1d_c127_a2ff_a8de, 0xa14b_5e77_efe7_5928, 0xf828_af60_6b4d_3dba, 0x9c64_8139_053f_b521,
        0x9e3e_cb66_2395_b442, 0x858e_06b7_0404_e9cd, 0xc6],
    y: [0x88be_9476_9fd1_6650, 0x353c_7086_a272_c240, 0xc550_b901_3fad_0761, 0x97ee_7299_5ef4_2640, 0x17af_bd17_273e_662c, 0x98f5_4449_579b_4468,
        0x5c8a_5fb4_2c7d_1bd9, 0x3929_6a78_9a3b_c004, 0x118])

private struct CurveGroup<Field: CurveField> {
    private struct Point {
        let x, y, z: Field
    }

    private struct Entry {
        let point: Point
        let square, cube: Field

        init(_ point: Point) {
            self.point = point
            square = point.z.squared
            cube = square * point.z
        }
    }

    private let size: Int
    private let order: Modulus
    private let b: Field
    private var table: [Point] = []

    init?(size: Int, order: [UInt64], b: [UInt64], x: [UInt64], y: [UInt64]) {
        guard let order = Modulus(order) else { return nil }
        self.size = size
        self.order = order
        self.b = Field(b)
        table = flat(odd(Point(x: Field(x), y: Field(y), z: .one), 32))
    }

    func verify(r: ArraySlice<UInt8>, s: ArraySlice<UInt8>, digest: [UInt8], point: ArraySlice<UInt8>) -> Bool {
        let count = Field.prime.count, zero = [UInt64](repeating: 0, count: count), unit = [1] + zero.dropLast()
        guard let key = decode(point), let r = Modulus.limbs(r, count: count), let s = Modulus.limbs(s, count: count),
              let hash = Modulus.limbs(digest, count: count),
              r != zero, s != zero, Modulus.less(r, order.limbs), Modulus.less(s, order.limbs) else { return false }
        let inverse = order.enter(order.inverse(s))
        guard order.multiply(s, inverse) == unit else { return false }
        let first = order.multiply(order.reduce(hash), inverse), second = order.multiply(r, inverse)
        let entries = odd(key, 8).map(Entry.init), digits = [signed(first, 7), signed(second, 5)]
        var sum = Point(x: .one, y: .one, z: .zero)
        for bit in (0...(size * 8)).reversed() {
            if sum.z != .zero { sum = double(sum) }
            if digits[0][bit] != 0 {
                let digit = digits[0][bit], entry = table[abs(digit) / 2]
                sum = add(sum, Point(x: entry.x, y: digit > 0 ? entry.y : .zero - entry.y, z: .one), nil)
            }
            if digits[1][bit] != 0 {
                let digit = digits[1][bit], entry = entries[abs(digit) / 2], point = entry.point
                sum = add(sum, Point(x: point.x, y: digit > 0 ? point.y : .zero - point.y, z: point.z), entry)
            }
        }
        guard sum.z != .zero else { return false }
        let scale = sum.z.squared
        if Field(r) * scale == sum.x { return true }
        let (other, carry) = Modulus.total(r, order.limbs)
        return !carry && Modulus.less(other, Field.prime) && Field(other) * scale == sum.x
    }

    private func odd(_ point: Point, _ count: Int) -> [Point] {
        let step = double(point)
        var result = [point]
        let entry = Entry(step)
        for index in 1..<count { result.append(add(result[index - 1], step, entry)) }
        return result
    }

    private func flat(_ points: [Point]) -> [Point] {
        var products = [Field.one], result = points
        for point in points { products.append(products[products.count - 1] * point.z) }
        var inverse = products[points.count].inverse
        for index in points.indices.reversed() {
            let z = inverse * products[index], zz = z.squared
            inverse = inverse * points[index].z
            result[index] = Point(x: points[index].x * zz, y: points[index].y * (zz * z), z: .one)
        }
        return result
    }

    private func signed(_ value: [UInt64], _ width: Int) -> [Int] {
        var result = [Int](repeating: 0, count: size * 8 + 1)
        var carry = 0, bit = 0
        func at(_ index: Int) -> Int { index < size * 8 ? Int(value[index / 64] >> UInt64(index % 64) & 1) : 0 }
        while bit <= size * 8 {
            guard at(bit) + carry == 1 else { bit += 1; continue }
            var digit = carry
            for index in 0..<width { digit += at(bit + index) << index }
            carry = digit >> (width - 1)
            result[bit] = digit - carry << width
            bit += width
        }
        return result
    }

    private func decode(_ bytes: ArraySlice<UInt8>) -> Point? {
        let count = Field.prime.count
        let base = bytes.startIndex
        guard bytes.count == 1 + 2 * size, bytes[base] == 4,
              let x = Modulus.limbs(bytes[(base + 1)..<(base + 1 + size)], count: count),
              let y = Modulus.limbs(bytes[(base + 1 + size)..<(base + 1 + 2 * size)], count: count),
              Modulus.less(x, Field.prime), Modulus.less(y, Field.prime) else { return nil }
        let point = Point(x: Field(x), y: Field(y), z: .one)
        return point.y.squared == point.x.squared * point.x - point.x.tripled + b ? point : nil
    }

    private func double(_ p: Point) -> Point {
        let zz = p.z.squared, yy = p.y.squared, four = (p.x * yy).doubled.doubled
        let slope = ((p.x - zz) * (p.x + zz)).tripled
        let x = slope.squared - four.doubled
        return Point(x: x, y: slope * (four - x) - yy.squared.doubled.doubled.doubled, z: (p.y * p.z).doubled)
    }

    private func add(_ p: Point, _ q: Point, _ entry: Entry?) -> Point {
        if p.z == .zero { return q }
        let pp = p.z.squared, left = entry.map { p.x * $0.square } ?? p.x, top = entry.map { p.y * $0.cube } ?? p.y
        let width = q.x * pp - left, height = q.y * (p.z * pp) - top
        if width == .zero { return height == .zero ? double(p) : Point(x: .one, y: .one, z: .zero) }
        let square = width.squared, cube = square * width, middle = left * square
        let x = height.squared - cube - middle.doubled
        return Point(x: x, y: height * (middle - x) - top * cube, z: (entry == nil ? p.z : p.z * q.z) * width)
    }
}
