import LoomWireBytes

struct LoomJSONReader {
    private enum Failure: Error { case invalid }

    private struct Layout {
        var key = 0..<0
        var names: [String] = []
        var literal: LoomRecordLiteral?
        var firstLonger: Int?
        var nextSibling: Int?
    }

    private static let maxLayouts = 1024
    private static let maxLayoutWidth = 64
    private static let maxSiblings = 16

    private var scanner: LoomJSONScanner
    private var nodes: Int
    private var layouts = [Layout()]
    private let uniqueKeys: Bool
    private let strict: Bool

    init(_ bytes: [UInt8], nodes: Int, uniqueKeys: Bool = false, strict: Bool = false) {
        scanner = LoomJSONScanner(bytes, skipBOM: true)
        self.nodes = nodes
        self.uniqueKeys = uniqueKeys
        self.strict = strict
    }

    mutating func read(depth: Int) -> Value? {
        guard let value = try? value(depth: depth) else { return nil }
        scanner.skipWhitespace()
        return scanner.isAtEnd ? value : nil
    }

    private mutating func value(depth: Int) throws -> Value {
        guard nodes > 0 else { throw Failure.invalid }
        nodes -= 1
        scanner.skipWhitespace()
        guard let byte = scanner.byte else { throw Failure.invalid }
        switch byte {
        case 34:
            guard let text = scanner.readString() else { throw Failure.invalid }
            return .string(text)
        case 45, 48...57:
            guard let number = scanner.readNumber(mode: strict ? .exact : .exactIntegers) else { throw Failure.invalid }
            switch number {
            case let .int(integer): return .int(integer)
            case let .double(scalar): return .double(scalar)
            }
        case 91: return .list(try array(depth: depth))
        case 123: return .record(try record(depth: depth))
        case 110:
            guard scanner.takeNull() else { throw Failure.invalid }
            return .null
        case 116:
            guard scanner.takeTrue() else { throw Failure.invalid }
            return .bool(true)
        case 102:
            guard scanner.takeFalse() else { throw Failure.invalid }
            return .bool(false)
        default: throw Failure.invalid
        }
    }

    private mutating func beginContainer(_ depth: Int) throws {
        guard depth > 0 else { throw Failure.invalid }
        scanner.advance()
        scanner.skipWhitespace()
    }

    private mutating func ended(_ close: UInt8) throws -> Bool {
        guard let ended = scanner.consumeContainerEnd(close, allowTrailingComma: !strict) else { throw Failure.invalid }
        return ended
    }

    private mutating func array(depth: Int) throws -> [Value] {
        try beginContainer(depth)
        if scanner.take(93) { return [] }
        var values: [Value] = []
        repeat {
            values.append(try value(depth: depth - 1))
        } while try !ended(93)
        return values
    }

    private mutating func record(depth: Int) throws -> LoomRecord {
        try beginContainer(depth)
        if scanner.take(125) { return LoomRecord() }
        var layout = 0
        var values: [Value] = []
        repeat {
            guard let longer = try layoutWithNextKey(after: layout) else {
                return try unusualRecord(depth: depth, names: layouts[layout].names, values: values)
            }
            let value = try member(depth: depth)
            if layouts[longer].names.count > values.count { values.append(value) }
            layout = longer
        } while try !ended(125)
        let literal = layouts[layout].literal ?? LoomRecordLiteral(layouts[layout].names)
        layouts[layout].literal = literal
        return literal.make(values, from: 0)
    }

    private mutating func layoutWithNextKey(after layout: Int) throws -> Int? {
        var previous: Int?
        var candidate = layouts[layout].firstLonger
        var siblings = 0
        while let index = candidate {
            if scanner.skipBytes(layouts[index].key) { return index }
            previous = index
            candidate = layouts[index].nextSibling
            siblings += 1
        }
        guard siblings < Self.maxSiblings, layouts.count < Self.maxLayouts, layouts[layout].names.count < Self.maxLayoutWidth else { return nil }
        let start = scanner.cursor
        guard let name = scanner.readString() else { throw Failure.invalid }
        var longer = Layout(key: start..<scanner.cursor, names: layouts[layout].names)
        if !longer.names.contains(name) { longer.names.append(name) } else if uniqueKeys { throw Failure.invalid }
        if let previous { layouts[previous].nextSibling = layouts.count } else { layouts[layout].firstLonger = layouts.count }
        layouts.append(longer)
        return layouts.count - 1
    }

    private mutating func member(depth: Int) throws -> Value {
        scanner.skipWhitespace()
        guard scanner.take(58) else { throw Failure.invalid }
        return try value(depth: depth - 1)
    }

    private mutating func unusualRecord(depth: Int, names: [String], values: [Value]) throws -> LoomRecord {
        var fields = Dictionary(uniqueKeysWithValues: zip(names, values))
        repeat {
            guard let key = scanner.readString() else { throw Failure.invalid }
            let value = try member(depth: depth)
            if fields[key] == nil { fields[key] = value } else if uniqueKeys { throw Failure.invalid }
        } while try !ended(125)
        return LoomRecord(fields)
    }
}
