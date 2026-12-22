import Foundation

struct LoomJSONReader<Bytes: Collection> where Bytes.Element == UInt8 {
    private enum Failure: Error { case invalid }

    private let bytes: Bytes
    private var cursor: Bytes.Index
    private var nodes: Int
    private let uniqueKeys: Bool
    private let strict: Bool

    init(_ bytes: Bytes, nodes: Int, uniqueKeys: Bool = false, strict: Bool = false) {
        self.bytes = bytes
        cursor = bytes.starts(with: [0xef, 0xbb, 0xbf]) ? bytes.index(bytes.startIndex, offsetBy: 3) : bytes.startIndex
        self.nodes = nodes
        self.uniqueKeys = uniqueKeys
        self.strict = strict
    }

    mutating func read(depth: Int) -> Value? {
        guard let value = try? value(depth: depth) else { return nil }
        skipWhitespace()
        return cursor == bytes.endIndex ? value : nil
    }

    private var byte: UInt8? {
        cursor == bytes.endIndex ? nil : bytes[cursor]
    }

    private mutating func next() { bytes.formIndex(after: &cursor) }

    private mutating func take(_ expected: UInt8) -> Bool {
        guard byte == expected else { return false }
        next()
        return true
    }

    private mutating func expect(_ expected: UInt8) throws {
        guard take(expected) else { throw Failure.invalid }
    }

    private mutating func skipWhitespace() {
        while let byte, byte == 32 || byte == 10 || byte == 13 || byte == 9 { next() }
    }

    private mutating func value(depth: Int, preceding: [Value] = []) throws -> Value {
        guard nodes > 0 else { throw Failure.invalid }
        nodes -= 1
        skipWhitespace()
        guard let byte else { throw Failure.invalid }
        switch byte {
        case 34: return .string(try string())
        case 45, 48...57: return try number()
        case 91: return .list(try array(depth: depth))
        case 123: return .record(try record(depth: depth, shape: Self.repeatedShape(in: preceding)))
        case 110: try literal("null"); return .null
        case 116: try literal("true"); return .bool(true)
        case 102: try literal("false"); return .bool(false)
        default: throw Failure.invalid
        }
    }

    private mutating func literal(_ text: String) throws {
        for byte in text.utf8 { try expect(byte) }
    }

    private mutating func beginContainer(_ depth: Int) throws {
        guard depth > 0 else { throw Failure.invalid }
        next()
        skipWhitespace()
    }

    private mutating func ended(_ close: UInt8) throws -> Bool {
        skipWhitespace()
        if take(close) { return true }
        try expect(44)
        skipWhitespace()
        return !strict && take(close)
    }

    private mutating func array(depth: Int) throws -> [Value] {
        try beginContainer(depth)
        if take(93) { return [] }
        var values: [Value] = []
        repeat {
            let element = try value(depth: depth - 1, preceding: values)
            values.append(element)
        } while try !ended(93)
        return values
    }

    private static func repeatedShape(in values: [Value]) -> LoomShape? {
        guard values.count >= 2,
              case let .record(last) = values[values.count - 1],
              case let .record(previous) = values[values.count - 2],
              last.shape === previous.shape, last.shape.count <= UInt64.bitWidth else { return nil }
        return last.shape
    }

    private mutating func record(depth: Int, shape: LoomShape?) throws -> LoomRecord {
        try beginContainer(depth)
        if take(125) { return LoomRecord() }
        var fields: [String: Value] = [:]
        var ordered: [Value] = []
        var seen: UInt64 = 0
        func copyFields(from shape: LoomShape) {
            fields.reserveCapacity(seen.nonzeroBitCount)
            for i in shape.keys.indices where seen & (UInt64(1) << i) != 0 {
                fields[shape.keys[i]] = ordered[i]
            }
        }
        repeat {
            let key = try string()
            skipWhitespace()
            try expect(58)
            let value = try value(depth: depth - 1)
            if fields.isEmpty, let shape, let index = shape.index(of: key),
               shape.keys[index].utf8.elementsEqual(key.utf8) {
                let bit = UInt64(1) << index
                if seen & bit == 0 {
                    if ordered.isEmpty { ordered = Array(repeating: .null, count: shape.count) }
                    ordered[index] = value
                    seen |= bit
                } else if uniqueKeys {
                    throw Failure.invalid
                }
            } else {
                if fields.isEmpty, let shape, seen != 0 { copyFields(from: shape) }
                if fields[key] == nil { fields[key] = value } else if uniqueKeys { throw Failure.invalid }
            }
        } while try !ended(125)
        if fields.isEmpty, let shape, seen != 0 {
            if seen.nonzeroBitCount == shape.count {
                return LoomRecord(shape: LoomShape.of(sorted: shape.keys), values: ordered)
            }
            copyFields(from: shape)
        }
        return LoomRecord(fields)
    }

    private mutating func string() throws -> String {
        try expect(34)
        var start = cursor
        var output: String?
        while let byte {
            switch byte {
            case 34:
                let fragment = String(decoding: bytes[start..<cursor], as: UTF8.self)
                next()
                return output.map { $0 + fragment } ?? fragment
            case 92:
                if output == nil { output = "" }
                output?.append(String(decoding: bytes[start..<cursor], as: UTF8.self))
                next()
                let scalar = try escape()
                output?.unicodeScalars.append(scalar)
                start = cursor
            case 0..<32:
                throw Failure.invalid
            default:
                next()
            }
        }
        throw Failure.invalid
    }

    private mutating func escape() throws -> Unicode.Scalar {
        guard let byte else { throw Failure.invalid }
        next()
        switch byte {
        case 34, 47, 92: return Unicode.Scalar(byte)
        case 98: return "\u{8}"
        case 102: return "\u{c}"
        case 110: return "\n"
        case 114: return "\r"
        case 116: return "\t"
        case 117:
            let first = try hexUnit()
            if (0xd800...0xdbff).contains(first) {
                try expect(92)
                try expect(117)
                let second = try hexUnit()
                guard (0xdc00...0xdfff).contains(second),
                      let scalar = Unicode.Scalar(0x10000 + ((first - 0xd800) << 10) + second - 0xdc00) else {
                    throw Failure.invalid
                }
                return scalar
            }
            guard let scalar = Unicode.Scalar(first) else { throw Failure.invalid }
            return scalar
        default:
            throw Failure.invalid
        }
    }

    private mutating func hexUnit() throws -> UInt32 {
        var result: UInt32 = 0
        for _ in 0..<4 {
            guard let byte else { throw Failure.invalid }
            let digit: UInt8
            switch byte {
            case 48...57: digit = byte - 48
            case 65...70: digit = byte - 55
            case 97...102: digit = byte - 87
            default: throw Failure.invalid
            }
            result = (result << 4) | UInt32(digit)
            next()
        }
        return result
    }

    private mutating func digits() -> Int {
        let start = cursor
        while let byte, (48...57).contains(byte) { next() }
        return bytes.distance(from: start, to: cursor)
    }

    private mutating func number() throws -> Value {
        let start = cursor
        let negative = take(45)
        let significandStart = cursor
        var whole = 0
        var magnitude: UInt64 = 0
        if take(48) {
            if let byte, (48...57).contains(byte) { throw Failure.invalid }
            whole = 1
        } else {
            while let byte, (48...57).contains(byte) {
                if whole < 19 { magnitude = magnitude * 10 + UInt64(byte - 48) }
                whole += 1
                next()
            }
        }
        guard whole > 0 else { throw Failure.invalid }
        var fraction = 0
        if take(46) {
            fraction = digits()
            guard fraction > 0 else { throw Failure.invalid }
        }
        let significandEnd = cursor
        var exponent = 0
        let hasExponent = take(101) || take(69)
        if hasExponent {
            let negExponent = take(45)
            if !negExponent { _ = take(43) }
            let exponentStart = cursor
            guard digits() > 0 else { throw Failure.invalid }
            exponent = Int(String(decoding: bytes[exponentStart..<cursor], as: UTF8.self)) ?? 100_000
            exponent = min(exponent, 100_000) * (negExponent ? -1 : 1)
        }
        if fraction == 0, !hasExponent, whole <= 19 {
            if negative, magnitude == UInt64(Int.max) + 1 { return .int(Int.min) }
            if let integer = Int(exactly: magnitude) { return .int(negative ? -integer : integer) }
        }
        let token = String(decoding: bytes[start..<cursor], as: UTF8.self)
        guard let scalar = Double(token), scalar.isFinite else { throw Failure.invalid }
        if strict { return .double(scalar) }
        if scalar == 0 { return .int(0) }
        if scalar.rounded(.towardZero) == scalar,
           let integer = exactInteger(bytes[significandStart..<significandEnd], negative: negative,
                                      digits: whole + fraction, shift: exponent - fraction) {
            return .int(integer)
        }
        return .double(scalar)
    }

    private func exactInteger(_ significand: Bytes.SubSequence, negative: Bool, digits: Int, shift: Int) -> Int? {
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
