enum SignatureKey {
    case rsa(modulus: [UInt8], exponent: [UInt8])
    case curve(SignatureCurve, point: [UInt8])
}

protocol LimbStorage: Equatable, Sendable {
    var count: Int { get }
    subscript(index: Int) -> UInt64 { get set }
    static func zero(_ count: Int) -> Self
    static var bits: UInt64 { get }
}

extension LimbStorage {
    static var bits: UInt64 { 0 }
}

extension Array: LimbStorage where Element == UInt64 {
    static func zero(_ count: Int) -> [UInt64] { [UInt64](repeating: 0, count: count) }
}

struct Limbs4: LimbStorage {
    private var w0: UInt64 = 0, w1: UInt64 = 0, w2: UInt64 = 0, w3: UInt64 = 0
    var count: Int { 4 }
    subscript(index: Int) -> UInt64 {
        @inline(__always) get {
            switch index {
            case 0: return w0
            case 1: return w1
            case 2: return w2
            default: return w3
            }
        }
        @inline(__always) set {
            switch index {
            case 0: w0 = newValue
            case 1: w1 = newValue
            case 2: w2 = newValue
            default: w3 = newValue
            }
        }
    }
    static func zero(_ count: Int) -> Limbs4 { Limbs4() }
}

struct Limbs6: LimbStorage {
    private var w0: UInt64 = 0, w1: UInt64 = 0, w2: UInt64 = 0, w3: UInt64 = 0, w4: UInt64 = 0, w5: UInt64 = 0
    var count: Int { 6 }
    subscript(index: Int) -> UInt64 {
        @inline(__always) get {
            switch index {
            case 0: return w0
            case 1: return w1
            case 2: return w2
            case 3: return w3
            case 4: return w4
            default: return w5
            }
        }
        @inline(__always) set {
            switch index {
            case 0: w0 = newValue
            case 1: w1 = newValue
            case 2: w2 = newValue
            case 3: w3 = newValue
            case 4: w4 = newValue
            default: w5 = newValue
            }
        }
    }
    static func zero(_ count: Int) -> Limbs6 { Limbs6() }
}

struct Limbs9: LimbStorage {
    private var w0: UInt64 = 0, w1: UInt64 = 0, w2: UInt64 = 0, w3: UInt64 = 0, w4: UInt64 = 0, w5: UInt64 = 0, w6: UInt64 = 0, w7: UInt64 = 0, w8: UInt64 = 0
    var count: Int { 9 }
    subscript(index: Int) -> UInt64 {
        @inline(__always) get {
            switch index {
            case 0: return w0
            case 1: return w1
            case 2: return w2
            case 3: return w3
            case 4: return w4
            case 5: return w5
            case 6: return w6
            case 7: return w7
            default: return w8
            }
        }
        @inline(__always) set {
            switch index {
            case 0: w0 = newValue
            case 1: w1 = newValue
            case 2: w2 = newValue
            case 3: w3 = newValue
            case 4: w4 = newValue
            case 5: w5 = newValue
            case 6: w6 = newValue
            case 7: w7 = newValue
            default: w8 = newValue
            }
        }
    }
    static func zero(_ count: Int) -> Limbs9 { Limbs9() }
    static var bits: UInt64 { 9 }
}

struct Modulus<Limbs: LimbStorage> {
    let limbs: Limbs
    let one: Limbs
    private let square: Limbs
    private let inverse: UInt64
    private let folded: Bool
    private let sparse: Bool

    init?(_ limbs: Limbs, plain: Bool = false, folded: Bool = false) {
        let count = limbs.count
        guard count > 1, limbs[0] & 1 == 1, limbs[count - 1] != 0 else { return nil }
        self.limbs = limbs
        self.folded = folded
        sparse = count == 4 && limbs[0] == .max && limbs[1] == 0xffff_ffff && limbs[2] == 0
        var inverse: UInt64 = 1
        for _ in 0..<6 { inverse = inverse &* (2 &- limbs[0] &* inverse) }
        self.inverse = 0 &- inverse
        let top = 63 - limbs[count - 1].leadingZeroBitCount
        var value = Limbs.zero(count)
        value[folded ? 0 : count - 1] = folded ? 1 : 1 << UInt64(top)
        if !folded { for _ in top..<64 { value = Self.sum(value, value, limbs) } }
        one = value
        if !plain && !folded {
            for _ in 0..<count { value = Self.sum(value, value, limbs) }
            for _ in 0..<6 { value = Self.multiply(value, value, limbs, self.inverse) }
        }
        square = value
    }

    static func limbs(_ bytes: [UInt8], count: Int) -> Limbs? {
        guard bytes.count <= count * 8 else { return nil }
        var result = Limbs.zero(count)
        for (index, byte) in bytes.reversed().enumerated() { result[index / 8] |= UInt64(byte) << UInt64(index % 8 * 8) }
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

    func multiply(_ a: Limbs, _ b: Limbs) -> Limbs {
        Limbs.bits != 0 && folded ? Self.fold(a, b, limbs) : limbs.count == 4 && sparse ? Self.short(a, b, limbs) : Self.multiply(a, b, limbs, inverse)
    }

    private static func short(_ a: Limbs, _ b: Limbs, _ limbs: Limbs) -> Limbs {
        let count = limbs.count
        var total = Limbs.zero(count), extra: UInt64 = 0
        for row in 0..<count {
            let digit = a[row]
            var carry: UInt64, over: Bool, rest = Limbs.zero(count)
            (carry, rest[0]) = accumulate(digit, b[0], total[0], 0)
            for index in 1..<count { (carry, total[index - 1]) = accumulate(digit, b[index], total[index], carry) }
            (total[count - 1], over) = extra.addingReportingOverflow(carry)
            extra = over ? 1 : 0
            (rest[3], rest[2]) = rest[0].multipliedFullWidth(by: limbs[3])
            rest[1] = rest[0] >> 32
            rest[0] <<= 32
            (total, over) = Self.total(total, rest)
            if over { extra &+= 1 }
        }
        return reduce(total, carry: extra != 0, limbs)
    }

    private static func fold(_ a: Limbs, _ b: Limbs, _ limbs: Limbs) -> Limbs {
        let count = limbs.count, bits = Limbs.bits
        var low = Limbs.zero(count), high = low, rest = low
        for row in 0..<count {
            let digit = a[row]
            var carry: UInt64
            (carry, low[row]) = accumulate(digit, b[0], high[0], 0)
            for index in 1..<count { (carry, high[index - 1]) = accumulate(digit, b[index], high[index], carry) }
            high[count - 1] = carry
        }
        var previous = low[count - 1]
        for index in 0..<count {
            rest[index] = previous >> bits | high[index] << (64 - bits)
            previous = high[index]
        }
        low[count - 1] &= 1 << bits - 1
        return sum(low, rest, limbs)
    }

    private static func multiply(_ a: Limbs, _ b: Limbs, _ limbs: Limbs, _ inverse: UInt64) -> Limbs {
        let count = limbs.count
        var total = Limbs.zero(count)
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
        var unit = Limbs.zero(limbs.count)
        unit[0] = 1
        return multiply(value, unit)
    }

    func inverse(_ value: Limbs) -> Limbs {
        let zero = Limbs.zero(limbs.count)
        var a = value, b = limbs, x = zero, y = zero
        x[0] = 1
        while a != zero {
            while a[0] & 1 == 0 {
                let (sum, carry) = x[0] & 1 == 0 ? (x, false) : Self.total(x, limbs)
                a = Self.half(a, false)
                x = Self.half(sum, carry)
            }
            if Self.less(a, b) {
                swap(&a, &b)
                swap(&x, &y)
            }
            a = Self.difference(a, b).0
            x = subtract(x, y)
        }
        return y
    }

    private static func half(_ value: Limbs, _ carry: Bool) -> Limbs {
        var result = value, top: UInt64 = carry ? 1 : 0
        for index in (0..<value.count).reversed() {
            result[index] = value[index] >> 1 | top << 63
            top = value[index] & 1
        }
        return result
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

enum RSASignature {
    private static let digestInfo: [UInt8] = [
        0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20
    ]

    static func verify(_ signature: [UInt8], digest: [UInt8], modulus: [UInt8], exponent: [UInt8]) -> Bool {
        let size = modulus.count
        guard (128...1024).contains(size), size > 128 || modulus[0] >= 0x80, signature.count == size, digest.count == 32, exponent.last.map({ $0 & 1 == 1 }) == true,
              let limbs = Modulus<[UInt64]>.limbs(modulus, count: (size + 7) / 8), let ring = Modulus(limbs, plain: true),
              let value = Modulus<[UInt64]>.limbs(signature, count: limbs.count), Modulus<[UInt64]>.less(value, limbs),
              let power = Modulus<[UInt64]>.limbs(exponent, count: 1), power != [1],
              let expected = Modulus<[UInt64]>.limbs([0, 1] + [UInt8](repeating: 0xff, count: size - 54) + [0] + digestInfo + digest, count: limbs.count)
        else { return false }
        let half = ring.power(shifted(value, limbs), [power[0] >> 1])
        return ring.multiply(ring.multiply(half, half), value) == expected
    }

    private static func shifted(_ value: [UInt64], _ limbs: [UInt64]) -> [UInt64] {
        let count = limbs.count, shift = UInt64(limbs[count - 1].leadingZeroBitCount)
        func top(_ high: UInt64, _ low: UInt64) -> UInt64 { high << shift | low >> (64 - shift) }
        let divisor = top(limbs[count - 1], limbs[count - 2])
        var rest = value
        for _ in 0..<count {
            let high = top(rest[count - 1], rest[count - 2]), low = top(rest[count - 2], rest[count - 3])
            let digit = divisor == .max ? high : (divisor + 1).dividingFullWidth((high, low)).quotient
            var borrow: UInt64 = 0, previous: UInt64 = 0
            for index in 0..<count {
                let product = digit.multipliedFullWidth(by: limbs[index])
                let (part, over) = product.low.addingReportingOverflow(borrow)
                let (word, under) = previous.subtractingReportingOverflow(part)
                previous = rest[index]
                rest[index] = word
                borrow = product.high
                if over { borrow &+= 1 }
                if under { borrow &+= 1 }
            }
            var extra = previous &- borrow
            while extra != 0 || !Modulus<[UInt64]>.less(rest, limbs) {
                let (next, under) = Modulus<[UInt64]>.difference(rest, limbs)
                rest = next
                if under { extra &-= 1 }
            }
        }
        return rest
    }
}

enum SignatureCurve {
    case p256, p384, p521

    static func named(_ identifier: [UInt8]) -> SignatureCurve? {
        switch identifier {
        case [0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07]: return .p256
        case [0x2b, 0x81, 0x04, 0x00, 0x22]: return .p384
        case [0x2b, 0x81, 0x04, 0x00, 0x23]: return .p521
        default: return nil
        }
    }

    func verify(r: [UInt8], s: [UInt8], digest: [UInt8], point: [UInt8]) -> Bool {
        switch self {
        case .p256: return group256?.verify(r: r, s: s, digest: digest, point: point) ?? false
        case .p384: return group384?.verify(r: r, s: s, digest: digest, point: point) ?? false
        case .p521: return group521?.verify(r: r, s: s, digest: digest, point: point) ?? false
        }
    }
}

private let group256 = CurveGroup<Limbs4>(
    size: 32,
    field: [0xffff_ffff_ffff_ffff, 0xffff_ffff, 0, 0xffff_ffff_0000_0001],
    order: [0xf3b9_cac2_fc63_2551, 0xbce6_faad_a717_9e84, 0xffff_ffff_ffff_ffff, 0xffff_ffff_0000_0000],
    b: [0x3bce_3c3e_27d2_604b, 0x651d_06b0_cc53_b0f6, 0xb3eb_bd55_7698_86bc, 0x5ac6_35d8_aa3a_93e7],
    x: [0xf4a1_3945_d898_c296, 0x7703_7d81_2deb_33a0, 0xf8bc_e6e5_63a4_40f2, 0x6b17_d1f2_e12c_4247],
    y: [0xcbb6_4068_37bf_51f5, 0x2bce_3357_6b31_5ece, 0x8ee7_eb4a_7c0f_9e16, 0x4fe3_42e2_fe1a_7f9b])
private let group384 = CurveGroup<Limbs6>(
    size: 48,
    field: [0xffff_ffff, 0xffff_ffff_0000_0000, 0xffff_ffff_ffff_fffe] + [UInt64](repeating: .max, count: 3),
    order: [0xecec_196a_ccc5_2973, 0x581a_0db2_48b0_a77a, 0xc763_4d81_f437_2ddf] + [UInt64](repeating: .max, count: 3),
    b: [0x2a85_c8ed_d3ec_2aef, 0xc656_398d_8a2e_d19d, 0x0314_088f_5013_875a, 0x181d_9c6e_fe81_4112, 0x988e_056b_e3f8_2d19, 0xb331_2fa7_e23e_e7e4],
    x: [0x3a54_5e38_7276_0ab7, 0x5502_f25d_bf55_296c, 0x59f7_41e0_8254_2a38, 0x6e1d_3b62_8ba7_9b98, 0x8eb1_c71e_f320_ad74, 0xaa87_ca22_be8b_0537],
    y: [0x7a43_1d7c_90ea_0e5f, 0x0a60_b1ce_1d7e_819d, 0xe9da_3113_b5f0_b8c0, 0xf8f4_1dbd_289a_147c, 0x5d9e_98bf_9292_dc29, 0x3617_de4a_9626_2c6f])
private let group521 = CurveGroup<Limbs9>(
    size: 66,
    field: [UInt64](repeating: .max, count: 8) + [0x1ff],
    order: [0xbb6f_b71e_9138_6409, 0x3bb5_c9b8_899c_47ae, 0x7fcc_0148_f709_a5d0, 0x5186_8783_bf2f_966b, 0xffff_ffff_ffff_fffa, .max, .max, .max, 0x1ff],
    b: [0xef45_1fd4_6b50_3f00, 0x3573_df88_3d2c_34f1, 0x1652_c0bd_3bb1_bf07, 0x5619_3951_ec7e_937b, 0xb8b4_8991_8ef1_09e1, 0xa2da_725b_99b3_15f3,
        0x929a_21a0_b685_40ee, 0x953e_b961_8e1c_9a1f, 0x51],
    x: [0xf97e_7e31_c2e5_bd66, 0x3348_b3c1_856a_429b, 0xfe1d_c127_a2ff_a8de, 0xa14b_5e77_efe7_5928, 0xf828_af60_6b4d_3dba, 0x9c64_8139_053f_b521,
        0x9e3e_cb66_2395_b442, 0x858e_06b7_0404_e9cd, 0xc6],
    y: [0x88be_9476_9fd1_6650, 0x353c_7086_a272_c240, 0xc550_b901_3fad_0761, 0x97ee_7299_5ef4_2640, 0x17af_bd17_273e_662c, 0x98f5_4449_579b_4468,
        0x5c8a_5fb4_2c7d_1bd9, 0x3929_6a78_9a3b_c004, 0x118])

private struct CurveGroup<Limbs: LimbStorage> {
    private struct Point {
        let x: Limbs
        let y: Limbs
        let z: Limbs
    }

    private let size: Int
    private let field: Modulus<Limbs>
    private let order: Modulus<Limbs>
    private let b: Limbs
    private let zero: Limbs
    private var table: [Point] = []

    init?(size: Int, field: [UInt64], order: [UInt64], b: [UInt64], x: [UInt64], y: [UInt64]) {
        func load(_ words: [UInt64]) -> Limbs {
            var result = Limbs.zero(words.count)
            for index in words.indices { result[index] = words[index] }
            return result
        }
        guard let field = Modulus(load(field), folded: Limbs.bits != 0), let order = Modulus(load(order)) else { return nil }
        self.size = size
        self.field = field
        self.order = order
        self.b = field.enter(load(b))
        zero = Limbs.zero(field.limbs.count)
        table = flat(odd(Point(x: field.enter(load(x)), y: field.enter(load(y)), z: field.one), 32))
    }

    func verify(r: [UInt8], s: [UInt8], digest: [UInt8], point: [UInt8]) -> Bool {
        let count = field.limbs.count
        guard let key = decode(point), let r = Modulus<Limbs>.limbs(r, count: count), let s = Modulus<Limbs>.limbs(s, count: count),
              let hash = Modulus<Limbs>.limbs(digest, count: count),
              r != zero, s != zero, Modulus.less(r, order.limbs), Modulus.less(s, order.limbs) else { return false }
        var unit = zero
        unit[0] = 1
        let inverse = order.enter(order.inverse(s))
        guard order.multiply(s, inverse) == unit else { return false }
        let first = order.multiply(order.reduce(hash), inverse), second = order.multiply(r, inverse)
        let tables = [table, odd(key, 8)], digits = [signed(first, 7), signed(second, 5)]
        var sum = Point(x: field.one, y: field.one, z: zero)
        for bit in (0...(size * 8)).reversed() {
            if sum.z != zero { sum = double(sum) }
            for index in 0...1 where digits[index][bit] != 0 {
                let digit = digits[index][bit], entry = tables[index][abs(digit) / 2]
                sum = add(sum, digit > 0 ? entry : Point(x: entry.x, y: field.subtract(zero, entry.y), z: entry.z))
            }
        }
        guard sum.z != zero else { return false }
        let scale = field.multiply(sum.z, sum.z), x = field.leave(sum.x)
        if field.multiply(r, scale) == x { return true }
        let (other, carry) = Modulus.total(r, order.limbs)
        return !carry && Modulus.less(other, field.limbs) && field.multiply(other, scale) == x
    }

    private func odd(_ point: Point, _ count: Int) -> [Point] {
        let step = double(point)
        var result = [point]
        for index in 1..<count { result.append(add(result[index - 1], step)) }
        return result
    }

    private func flat(_ points: [Point]) -> [Point] {
        var products = [field.one], result = points, two = zero
        for point in points { products.append(field.multiply(products[products.count - 1], point.z)) }
        two[0] = 2
        var inverse = field.power(products[points.count], field.subtract(field.limbs, two))
        for index in points.indices.reversed() {
            let z = field.multiply(inverse, products[index]), zz = field.multiply(z, z)
            inverse = field.multiply(inverse, points[index].z)
            result[index] = Point(x: field.multiply(points[index].x, zz), y: field.multiply(points[index].y, field.multiply(zz, z)), z: field.one)
        }
        return result
    }

    private func signed(_ value: Limbs, _ width: Int) -> [Int] {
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

    private func decode(_ bytes: [UInt8]) -> Point? {
        let count = field.limbs.count
        guard bytes.count == 1 + 2 * size, bytes[0] == 4,
              let x = Modulus<Limbs>.limbs(Array(bytes[1...size]), count: count), let y = Modulus<Limbs>.limbs(Array(bytes[(size + 1)...]), count: count),
              Modulus.less(x, field.limbs), Modulus.less(y, field.limbs) else { return nil }
        let point = Point(x: field.enter(x), y: field.enter(y), z: field.one)
        let cube = field.multiply(field.multiply(point.x, point.x), point.x)
        guard field.multiply(point.y, point.y) == field.add(field.subtract(cube, triple(point.x)), b) else { return nil }
        return point
    }

    private func twice(_ value: Limbs) -> Limbs { field.add(value, value) }

    private func triple(_ value: Limbs) -> Limbs { field.add(twice(value), value) }

    private func double(_ p: Point) -> Point {
        let zz = field.multiply(p.z, p.z), yy = field.multiply(p.y, p.y), xyy = field.multiply(p.x, yy)
        let slope = triple(field.multiply(field.subtract(p.x, zz), field.add(p.x, zz)))
        let four = twice(twice(xyy))
        let x = field.subtract(field.multiply(slope, slope), twice(four))
        let fourth = twice(twice(twice(field.multiply(yy, yy))))
        return Point(x: x, y: field.subtract(field.multiply(slope, field.subtract(four, x)), fourth), z: twice(field.multiply(p.y, p.z)))
    }

    private func add(_ p: Point, _ q: Point) -> Point {
        if p.z == zero { return q }
        let flat = q.z == field.one, pp = field.multiply(p.z, p.z), qq = flat ? q.z : field.multiply(q.z, q.z)
        let left = flat ? p.x : field.multiply(p.x, qq), top = flat ? p.y : field.multiply(p.y, field.multiply(q.z, qq))
        let width = field.subtract(field.multiply(q.x, pp), left), height = field.subtract(field.multiply(q.y, field.multiply(p.z, pp)), top)
        if width == zero { return height == zero ? double(p) : Point(x: field.one, y: field.one, z: zero) }
        let square = field.multiply(width, width), cube = field.multiply(square, width), middle = field.multiply(left, square)
        let x = field.subtract(field.subtract(field.multiply(height, height), cube), twice(middle))
        return Point(x: x, y: field.subtract(field.multiply(height, field.subtract(middle, x)), field.multiply(top, cube)),
                     z: field.multiply(flat ? p.z : field.multiply(p.z, q.z), width))
    }
}
