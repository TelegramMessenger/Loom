import Foundation
import LoomWireBytes

enum JValue {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JValue])
    case object(JObject)
    indirect case foundation(Any)
}

struct JObject: Sequence, ExpressibleByDictionaryLiteral {
    struct Field {
        let key: String
        let value: JValue
    }
    private enum Storage {
        case fields([Field])
        case foundation([String: Any])
    }
    private static let maxUnsorted = 8
    private let storage: Storage

    init(dictionaryLiteral elements: (String, JValue)...) { storage = .fields(elements.map { Field(key: $0, value: $1) }) }

    init(_ values: [String: Any]) { storage = .foundation(values) }

    init?(fields: [Field]) {
        let isWide = fields.count > Self.maxUnsorted
        let fields = isWide ? fields.sorted { Self.isOrdered($0.key, $1.key) } : fields
        let isRepeated = isWide
            ? zip(fields, fields.dropFirst()).contains { Self.isSame($0.key, $1.key) }
            : fields.indices.contains { index in fields[..<index].contains { Self.isSame($0.key, fields[index].key) } }
        if isRepeated { return nil }
        storage = .fields(fields)
    }

    var isEmpty: Bool {
        switch storage {
        case let .fields(fields): return fields.isEmpty
        case let .foundation(values): return values.isEmpty
        }
    }

    subscript(key: String) -> JValue? {
        switch storage {
        case let .foundation(values): return values[key].map(JValue.foundation)
        case let .fields(fields):
            guard fields.count > Self.maxUnsorted else { return fields.first { Self.isSame($0.key, key) }?.value }
            var low = 0, high = fields.count
            while low < high {
                let middle = (low + high) / 2
                if Self.isOrdered(fields[middle].key, key) { low = middle + 1 } else { high = middle }
            }
            return low < fields.count && Self.isSame(fields[low].key, key) ? fields[low].value : nil
        }
    }

    private static func isASCII(_ key: String) -> Bool { key.utf8.count == key.utf16.count }

    private static func isSame(_ first: String, _ second: String) -> Bool {
        guard first.utf8.count == second.utf8.count else { return false }
        return isASCII(first) && isASCII(second) ? first == second : first.utf8.elementsEqual(second.utf8)
    }

    private static func isOrdered(_ first: String, _ second: String) -> Bool {
        isASCII(first) && isASCII(second) ? first < second : first.utf8.lexicographicallyPrecedes(second.utf8)
    }

    func makeIterator() -> IndexingIterator<[(key: String, value: JValue)]> {
        switch storage {
        case let .fields(fields): return fields.map { (key: $0.key, value: $0.value) }.makeIterator()
        case let .foundation(values): return values.map { (key: $0, value: .foundation($1)) }.makeIterator()
        }
    }
}

struct GLTFJSONReader {
    private static let maxValues = 1 << 20
    private static let maxDepth = 128
    private static let maxShortNumber = 17

    private var scanner: LoomJSONScanner
    private var room = maxValues
    private var longNumbers: ArraySlice<Double>?
    private var values: [JValue] = []
    private var fields: [JObject.Field] = []

    init(_ data: Data) { scanner = LoomJSONScanner([UInt8](data)) }

    mutating func root(depth: Int) -> JObject? {
        scanner.skipWhitespace()
        guard case let .object(root)? = value(depth: min(depth, Self.maxDepth)) else { return nil }
        scanner.skipWhitespace()
        return scanner.isAtEnd ? root : nil
    }

    private mutating func value(depth: Int) -> JValue? {
        guard room > 0, let byte = scanner.byte else { return nil }
        room -= 1
        switch byte {
        case 34: return scanner.readString(rejectLeadingBOM: true).map(JValue.string)
        case 45, 48...57: return number().map(JValue.number)
        case 91: return depth > 0 ? array(depth: depth - 1) : nil
        case 123: return depth > 0 ? object(depth: depth - 1) : nil
        case 110: return scanner.takeNull() ? .null : nil
        case 116: return scanner.takeTrue() ? .bool(true) : nil
        case 102: return scanner.takeFalse() ? .bool(false) : nil
        default: return nil
        }
    }

    private mutating func array(depth: Int) -> JValue? {
        scanner.advance()
        scanner.skipWhitespace()
        if scanner.take(93) { return .array([]) }
        let first = values.count
        while let value = value(depth: depth) {
            values.append(value)
            guard let ended = scanner.consumeContainerEnd(93, allowTrailingComma: false) else { return nil }
            if ended {
                let list = Array(values[first...])
                values.removeLast(list.count)
                return .array(list)
            }
        }
        return nil
    }

    private mutating func object(depth: Int) -> JValue? {
        scanner.advance()
        scanner.skipWhitespace()
        if scanner.take(125) { return .object([:]) }
        let first = fields.count
        while let key = scanner.readString(rejectLeadingBOM: true) {
            scanner.skipWhitespace()
            guard scanner.take(58) else { return nil }
            scanner.skipWhitespace()
            guard let value = value(depth: depth) else { return nil }
            fields.append(JObject.Field(key: key, value: value))
            guard let ended = scanner.consumeContainerEnd(125, allowTrailingComma: false) else { return nil }
            if ended {
                let object = JObject(fields: Array(fields[first...]))
                fields.removeLast(fields.count - first)
                return object.map(JValue.object)
            }
        }
        return nil
    }

    private mutating func number() -> Double? {
        let start = scanner.cursor
        guard let parsed = scanner.readNumber(mode: .exact) else { return nil }
        if scanner.cursor - start > Self.maxShortNumber { return longNumber(from: start) }
        switch parsed {
        case let .int(value): return Double(value)
        case let .double(value): return value
        }
    }

    private mutating func longNumber(from start: Int) -> Double? {
        if longNumbers == nil {
            guard let found = readLongNumbers(from: start) else { return nil }
            longNumbers = found[...]
        }
        guard let next = longNumbers?.popFirst(), next.isFinite else { return nil }
        return next
    }

    private func readLongNumbers(from start: Int) -> [Double]? {
        let bytes = scanner.bytes
        var list: [UInt8] = [91]
        var index = start
        while index < bytes.count {
            let first = bytes[index]
            let begin = index
            index += 1
            if first == 34 {
                while index < bytes.count, bytes[index] != 34 { index += bytes[index] == 92 ? 2 : 1 }
                index += 1
            } else if first == 45 || (first >= 48 && first <= 57) {
                while index < bytes.count,
                      bytes[index] == 46 || [43, 45, 69, 101].contains(bytes[index]) || (bytes[index] >= 48 && bytes[index] <= 57) {
                    index += 1
                }
                if index - begin > Self.maxShortNumber {
                    if list.count > 1 { list.append(44) }
                    list += bytes[begin..<index]
                }
            }
        }
        list.append(93)
        guard let values = (try? JSONSerialization.jsonObject(with: Data(list))) as? [NSNumber] else { return nil }
        return values.map(\.doubleValue)
    }
}
