import Foundation
import LoomAssetWire
import LoomWireBytes

public enum LoomAssetJSONParser {
    public static func parse(_ data: Data, limits: LoomAssetValuePayload.Limits, requiresRecord: Bool,
                             uniqueKeys: Bool = false) throws -> LoomAssetValue {
        typealias Failure = LoomAssetValuePayload.Failure
        guard data.count <= limits.inputBytes else { throw Failure.malformed }
        var parser = Parser([UInt8](data), maxContainerDepth: limits.depth + (requiresRecord ? 1 : 0),
                            remaining: limits.nodes, uniqueKeys: uniqueKeys)
        parser.scanner.skipWhitespace()
        if requiresRecord {
            guard parser.scanner.byte == 0x7b else { throw Failure.malformed }
        }
        let result = try parser.parseValue(depth: limits.depth, containerDepth: 0)
        parser.scanner.skipWhitespace()
        guard parser.scanner.isAtEnd else { throw Failure.malformed }
        return result
    }

    private struct Parser {
        typealias Failure = LoomAssetValuePayload.Failure

        var scanner: LoomJSONScanner
        let maxContainerDepth: Int
        var remaining: Int
        let uniqueKeys: Bool

        init(_ bytes: [UInt8], maxContainerDepth: Int, remaining: Int, uniqueKeys: Bool) {
            scanner = LoomJSONScanner(bytes, skipBOM: true)
            self.maxContainerDepth = maxContainerDepth
            self.remaining = remaining
            self.uniqueKeys = uniqueKeys
        }

        mutating func parseValue(depth: Int, containerDepth: Int) throws -> LoomAssetValue {
            guard depth >= 0, remaining > 0, let b = scanner.byte else { throw Failure.malformed }
            remaining &-= 1
            switch b {
            case 0x7b:
                return try parseObject(depth: depth, containerDepth: containerDepth)
            case 0x5b:
                return try parseArray(depth: depth, containerDepth: containerDepth)
            case 0x22:
                guard let text = scanner.readString() else { throw Failure.malformed }
                return .string(text)
            case 0x74:
                guard scanner.takeTrue() else { throw Failure.malformed }
                return .bool(true)
            case 0x66:
                guard scanner.takeFalse() else { throw Failure.malformed }
                return .bool(false)
            case 0x6e:
                guard scanner.takeNull() else { throw Failure.malformed }
                return .null
            case 0x2d, 0x30...0x39:
                guard let number = scanner.readNumber(mode: .safeIntegers) else { throw Failure.malformed }
                switch number {
                case let .int(integer): return .int(integer)
                case let .double(scalar): return .double(scalar)
                }
            default:
                throw Failure.malformed
            }
        }

        private mutating func parseObject(depth: Int, containerDepth: Int) throws -> LoomAssetValue {
            guard containerDepth < maxContainerDepth else { throw Failure.malformed }
            scanner.advance()
            scanner.skipWhitespace()
            if scanner.take(0x7d) { return .record([:]) }
            var dict: [String: LoomAssetValue] = [:]
            let childDepth = depth &- 1
            let nextContainer = containerDepth &+ 1
            while true {
                guard let key = scanner.readString() else { throw Failure.malformed }
                let repeated = dict.index(forKey: key) != nil
                if uniqueKeys && repeated { throw Failure.malformed }
                scanner.skipWhitespace()
                guard scanner.take(0x3a) else { throw Failure.malformed }
                scanner.skipWhitespace()
                let value = try parseValue(depth: childDepth, containerDepth: nextContainer)
                if !repeated { dict[key] = value }
                guard let ended = scanner.consumeContainerEnd(0x7d, allowTrailingComma: true) else { throw Failure.malformed }
                if ended { return .record(dict) }
            }
        }

        private mutating func parseArray(depth: Int, containerDepth: Int) throws -> LoomAssetValue {
            guard containerDepth < maxContainerDepth else { throw Failure.malformed }
            scanner.advance()
            scanner.skipWhitespace()
            if scanner.take(0x5d) { return .list([]) }
            var list: [LoomAssetValue] = []
            let childDepth = depth &- 1
            let nextContainer = containerDepth &+ 1
            while true {
                list.append(try parseValue(depth: childDepth, containerDepth: nextContainer))
                guard let ended = scanner.consumeContainerEnd(0x5d, allowTrailingComma: true) else { throw Failure.malformed }
                if ended { return .list(list) }
            }
        }
    }
}
