public enum LoomJSONNumber: Equatable {
    case int(Int)
    case double(Double)
}

public struct LoomJSONScanner {
    public enum NumberMode {
        case exact
        case exactIntegers
        case safeIntegers
    }

    @usableFromInline
    static let powers: [Double] = [
        1e0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10,
        1e11, 1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19, 1e20, 1e21, 1e22
    ]

    public let bytes: [UInt8]
    public var cursor: Int
    @usableFromInline var stringBuffer: [UInt8] = []

    @inlinable
    public init(_ bytes: [UInt8], skipBOM: Bool = false) {
        self.bytes = bytes
        cursor = skipBOM && bytes.count >= 3 && bytes[0] == 0xef && bytes[1] == 0xbb && bytes[2] == 0xbf ? 3 : 0
    }

    @inlinable
    @inline(__always)
    public var byte: UInt8? {
        cursor < bytes.count ? bytes[cursor] : nil
    }

    @inlinable
    @inline(__always)
    public var isAtEnd: Bool {
        cursor == bytes.count
    }

    @inlinable
    @inline(__always)
    public mutating func advance(_ count: Int = 1) {
        cursor &+= count
    }

    @inlinable
    @inline(__always)
    public mutating func take(_ expected: UInt8) -> Bool {
        guard cursor < bytes.count, bytes[cursor] == expected else { return false }
        cursor &+= 1
        return true
    }

    @inlinable
    @inline(__always)
    public mutating func skipWhitespace() {
        let count = bytes.count
        while cursor < count {
            let b = bytes[cursor]
            if b > 0x20 { return }
            if b == 0x20 || b == 0x0a || b == 0x0d || b == 0x09 {
                cursor &+= 1
            } else {
                return
            }
        }
    }

    @inlinable
    @inline(__always)
    public mutating func takeNull() -> Bool {
        guard cursor &+ 4 <= bytes.count,
              bytes[cursor] == 0x6e, bytes[cursor &+ 1] == 0x75,
              bytes[cursor &+ 2] == 0x6c, bytes[cursor &+ 3] == 0x6c else { return false }
        cursor &+= 4
        return true
    }

    @inlinable
    @inline(__always)
    public mutating func takeTrue() -> Bool {
        guard cursor &+ 4 <= bytes.count,
              bytes[cursor] == 0x74, bytes[cursor &+ 1] == 0x72,
              bytes[cursor &+ 2] == 0x75, bytes[cursor &+ 3] == 0x65 else { return false }
        cursor &+= 4
        return true
    }

    @inlinable
    @inline(__always)
    public mutating func takeFalse() -> Bool {
        guard cursor &+ 5 <= bytes.count,
              bytes[cursor] == 0x66, bytes[cursor &+ 1] == 0x61,
              bytes[cursor &+ 2] == 0x6c, bytes[cursor &+ 3] == 0x73,
              bytes[cursor &+ 4] == 0x65 else { return false }
        cursor &+= 5
        return true
    }

    @inlinable
    @inline(__always)
    public mutating func consumeMemberSeparator() -> Bool {
        if !take(58) {
            skipWhitespace()
            guard take(58) else { return false }
        }
        skipWhitespace()
        return true
    }

    public enum ValueStart {
        case invalid
        case null
        case bool(Bool)
        case string(String)
        case number(LoomJSONNumber)
        case array
        case object
    }

    @inlinable
    @inline(__always)
    public mutating func readValueStart(allowContainers: Bool, numbers: NumberMode, rejectLeadingBOM: Bool = false) -> ValueStart {
        guard let byte else { return .invalid }
        switch byte {
        case 34: return readString(rejectLeadingBOM: rejectLeadingBOM).map(ValueStart.string) ?? .invalid
        case 45, 48...57: return readNumber(mode: numbers).map(ValueStart.number) ?? .invalid
        case 91, 123:
            guard allowContainers else { return .invalid }
            advance()
            skipWhitespace()
            return byte == 91 ? .array : .object
        case 110: return takeNull() ? .null : .invalid
        case 116: return takeTrue() ? .bool(true) : .invalid
        case 102: return takeFalse() ? .bool(false) : .invalid
        default: return .invalid
        }
    }

    @inlinable
    public mutating func skipBytes(_ range: Range<Int>) -> Bool {
        let length = range.count
        guard length <= bytes.count - cursor else { return false }
        for offset in 0..<length where bytes[range.lowerBound &+ offset] != bytes[cursor &+ offset] { return false }
        cursor &+= length
        return true
    }

    @inlinable
    public mutating func consumeContainerEnd(_ close: UInt8, allowTrailingComma: Bool) -> Bool? {
        skipWhitespace()
        if take(close) { return true }
        guard take(44) else { return nil }
        skipWhitespace()
        return allowTrailingComma && take(close)
    }

    @inlinable
    public mutating func readString(rejectLeadingBOM: Bool = false) -> String? {
        guard take(34) else { return nil }
        let start = cursor
        let count = bytes.count
        while cursor < count {
            let b = bytes[cursor]
            if b == 34 {
                let slice = bytes[start..<cursor]
                cursor &+= 1
                if rejectLeadingBOM, Self.startsWithBOM(slice) { return nil }
                return String(decoding: slice, as: UTF8.self)
            }
            if b == 92 {
                return readEscapedString(start: start, rejectLeadingBOM: rejectLeadingBOM)
            }
            if b < 32 { return nil }
            if b < 128 {
                cursor &+= 1
            } else {
                let length = Self.utf8SequenceLength(in: bytes, at: cursor)
                guard length > 0 else { return nil }
                cursor &+= length
            }
        }
        return nil
    }

    @usableFromInline
    @inline(never)
    mutating func readEscapedString(start: Int, rejectLeadingBOM: Bool) -> String? {
        let count = bytes.count
        stringBuffer.removeAll(keepingCapacity: true)
        if cursor > start { stringBuffer.append(contentsOf: bytes[start..<cursor]) }
        while cursor < count {
            let b = bytes[cursor]
            if b == 34 {
                cursor &+= 1
                if rejectLeadingBOM, Self.startsWithBOM(stringBuffer[...]) { return nil }
                return String(decoding: stringBuffer, as: UTF8.self)
            }
            if b == 92 {
                cursor &+= 1
                guard cursor < count else { return nil }
                let esc = bytes[cursor]
                cursor &+= 1
                switch esc {
                case 34, 47, 92: stringBuffer.append(esc)
                case 98: stringBuffer.append(0x08)
                case 102: stringBuffer.append(0x0c)
                case 110: stringBuffer.append(0x0a)
                case 114: stringBuffer.append(0x0d)
                case 116: stringBuffer.append(0x09)
                case 117:
                    guard let first = readHex4() else { return nil }
                    if first >= 0xd800 && first <= 0xdbff {
                        guard cursor &+ 2 <= count, bytes[cursor] == 92, bytes[cursor &+ 1] == 117 else { return nil }
                        cursor &+= 2
                        guard let second = readHex4(), second >= 0xdc00 && second <= 0xdfff else { return nil }
                        appendUTF8(0x10000 &+ ((first &- 0xd800) &<< 10) &+ (second &- 0xdc00))
                    } else if first >= 0xdc00 && first <= 0xdfff {
                        return nil
                    } else {
                        appendUTF8(first)
                    }
                default:
                    return nil
                }
            } else if b < 32 {
                return nil
            } else if b < 128 {
                let runStart = cursor
                cursor &+= 1
                while cursor < count {
                    let c = bytes[cursor]
                    if c < 32 || c >= 128 || c == 34 || c == 92 { break }
                    cursor &+= 1
                }
                stringBuffer.append(contentsOf: bytes[runStart..<cursor])
            } else {
                let length = Self.utf8SequenceLength(in: bytes, at: cursor)
                guard length > 0 else { return nil }
                stringBuffer.append(contentsOf: bytes[cursor..<(cursor &+ length)])
                cursor &+= length
            }
        }
        return nil
    }

    @inlinable
    public mutating func readNumber(mode: NumberMode = .exact) -> LoomJSONNumber? {
        let start = cursor
        let negative = take(45)
        let significandStart = cursor
        var whole = 0
        var magnitude: UInt64 = 0
        if take(48) {
            if let next = byte, next >= 48, next <= 57 { return nil }
            whole = 1
        } else {
            while let b = byte, b >= 48, b <= 57 {
                if whole < 19 { magnitude = magnitude &* 10 &+ UInt64(b &- 48) }
                whole &+= 1
                cursor &+= 1
            }
        }
        guard whole > 0 else { return nil }
        if byte != 46, byte != 101, byte != 69, whole <= 19 {
            if negative, magnitude == UInt64(Int.max) &+ 1 { return .int(Int.min) }
            if let integer = Int(exactly: magnitude) { return .int(negative ? -integer : integer) }
        }
        return finishNumber(start: start, negative: negative, significandStart: significandStart, whole: whole, magnitude: magnitude, mode: mode)
    }

    @usableFromInline
    @inline(never)
    mutating func finishNumber(start: Int, negative: Bool, significandStart: Int, whole: Int, magnitude: UInt64, mode: NumberMode) -> LoomJSONNumber? {
        var mantissa = magnitude
        var fraction = 0
        if take(46) {
            while let b = byte, b >= 48, b <= 57 {
                if whole &+ fraction < 19 { mantissa = mantissa &* 10 &+ UInt64(b &- 48) }
                fraction &+= 1
                cursor &+= 1
            }
            guard fraction > 0 else { return nil }
        }
        let significandEnd = cursor
        var exponent = 0
        if take(101) || take(69) {
            let negExponent = take(45)
            if !negExponent { _ = take(43) }
            let expStart = cursor
            var expMag = 0
            while let b = byte, b >= 48, b <= 57 {
                if expMag < 100_000 { expMag = expMag &* 10 &+ Int(b &- 48) }
                cursor &+= 1
            }
            guard cursor > expStart else { return nil }
            exponent = negExponent ? -min(expMag, 100_000) : min(expMag, 100_000)
        }
        let totalExp = exponent - fraction
        let scalar: Double
        if whole &+ fraction <= 19, mantissa <= (1 << 53), (-22...22).contains(totalExp) {
            let base = Double(mantissa)
            let scaled = totalExp >= 0 ? base * Self.powers[totalExp] : base / Self.powers[-totalExp]
            scalar = negative ? -scaled : scaled
        } else {
            guard let parsed = Double(String(decoding: bytes[start..<cursor], as: UTF8.self)), parsed.isFinite else { return nil }
            scalar = parsed
        }
        switch mode {
        case .exact:
            return .double(scalar)
        case .safeIntegers:
            if abs(scalar) < 1e16, let integer = Int(exactly: scalar) { return .int(integer) }
            return .double(scalar)
        case .exactIntegers:
            if scalar == 0 { return .int(0) }
            if scalar.rounded(.towardZero) == scalar,
               let integer = Self.exactInteger(bytes[significandStart..<significandEnd], negative: negative, digits: whole + fraction, shift: totalExp) {
                return .int(integer)
            }
            return .double(scalar)
        }
    }

    @usableFromInline
    @inline(__always)
    static func startsWithBOM(_ slice: ArraySlice<UInt8>) -> Bool {
        slice.count >= 3
            && slice[slice.startIndex] == 0xef
            && slice[slice.startIndex &+ 1] == 0xbb
            && slice[slice.startIndex &+ 2] == 0xbf
    }

    @usableFromInline
    @inline(__always)
    static func utf8SequenceLength(in bytes: [UInt8], at index: Int) -> Int {
        let count = bytes.count
        let lead = bytes[index]
        if lead >= 0xc2 && lead <= 0xdf {
            guard index &+ 1 < count else { return 0 }
            return (bytes[index &+ 1] & 0xc0) == 0x80 ? 2 : 0
        }
        if lead >= 0xe0 && lead <= 0xef {
            guard index &+ 2 < count else { return 0 }
            let b1 = bytes[index &+ 1]
            guard (bytes[index &+ 2] & 0xc0) == 0x80 else { return 0 }
            if lead == 0xe0 { return (b1 >= 0xa0 && b1 <= 0xbf) ? 3 : 0 }
            if lead == 0xed { return (b1 >= 0x80 && b1 <= 0x9f) ? 3 : 0 }
            return (b1 & 0xc0) == 0x80 ? 3 : 0
        }
        if lead >= 0xf0 && lead <= 0xf4 {
            guard index &+ 3 < count else { return 0 }
            let b1 = bytes[index &+ 1]
            guard (bytes[index &+ 2] & 0xc0) == 0x80, (bytes[index &+ 3] & 0xc0) == 0x80 else { return 0 }
            if lead == 0xf0 { return (b1 >= 0x90 && b1 <= 0xbf) ? 4 : 0 }
            if lead == 0xf4 { return (b1 >= 0x80 && b1 <= 0x8f) ? 4 : 0 }
            return (b1 & 0xc0) == 0x80 ? 4 : 0
        }
        return 0
    }

    @inline(__always)
    private mutating func readHex4() -> UInt32? {
        guard cursor &+ 4 <= bytes.count else { return nil }
        var value: UInt32 = 0
        for offset in 0..<4 {
            let c = bytes[cursor &+ offset]
            let digit: UInt32
            if c >= 0x30 && c <= 0x39 {
                digit = UInt32(c &- 0x30)
            } else if c >= 0x41 && c <= 0x46 {
                digit = UInt32(c &- 0x37)
            } else if c >= 0x61 && c <= 0x66 {
                digit = UInt32(c &- 0x57)
            } else {
                return nil
            }
            value = (value &<< 4) | digit
        }
        cursor &+= 4
        return value
    }

    @inline(__always)
    private mutating func appendUTF8(_ scalar: UInt32) {
        if scalar < 0x80 {
            stringBuffer.append(UInt8(scalar))
        } else if scalar < 0x800 {
            stringBuffer.append(UInt8(0xc0 | (scalar >> 6)))
            stringBuffer.append(UInt8(0x80 | (scalar & 0x3f)))
        } else if scalar < 0x10000 {
            stringBuffer.append(UInt8(0xe0 | (scalar >> 12)))
            stringBuffer.append(UInt8(0x80 | ((scalar >> 6) & 0x3f)))
            stringBuffer.append(UInt8(0x80 | (scalar & 0x3f)))
        } else {
            stringBuffer.append(UInt8(0xf0 | (scalar >> 18)))
            stringBuffer.append(UInt8(0x80 | ((scalar >> 12) & 0x3f)))
            stringBuffer.append(UInt8(0x80 | ((scalar >> 6) & 0x3f)))
            stringBuffer.append(UInt8(0x80 | (scalar & 0x3f)))
        }
    }

    private static func exactInteger(_ significand: ArraySlice<UInt8>, negative: Bool, digits: Int, shift: Int) -> Int? {
        guard (-digits...19).contains(shift) else { return nil }
        let kept = digits + min(shift, 0)
        var magnitude: UInt64 = 0
        for (index, byte) in significand.lazy.filter({ $0 != 46 }).enumerated() {
            if index >= kept {
                guard byte == 48 else { return nil }
            } else {
                let (scaled, overflow) = magnitude.multipliedReportingOverflow(by: 10)
                let (sum, sumOverflow) = scaled.addingReportingOverflow(UInt64(byte - 48))
                guard !overflow, !sumOverflow else { return nil }
                magnitude = sum
            }
        }
        for _ in 0..<max(shift, 0) {
            let (scaled, overflow) = magnitude.multipliedReportingOverflow(by: 10)
            guard !overflow else { return nil }
            magnitude = scaled
        }
        if negative, magnitude == UInt64(Int.max) + 1 { return Int.min }
        guard let value = Int(exactly: magnitude) else { return nil }
        return negative ? -value : value
    }
}
