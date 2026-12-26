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
            guard depth >= 0, remaining > 0 else { throw Failure.malformed }
            remaining &-= 1
            switch scanner.readValueStart(allowContainers: containerDepth < maxContainerDepth, numbers: .safeIntegers) {
            case .null: return .null
            case let .bool(flag): return .bool(flag)
            case let .string(text): return .string(text)
            case let .number(.int(integer)): return .int(integer)
            case let .number(.double(scalar)): return .double(scalar)
            case .array: return try parseArray(depth: depth, containerDepth: containerDepth)
            case .object: return try parseObject(depth: depth, containerDepth: containerDepth)
            case .invalid: throw Failure.malformed
            }
        }

        private mutating func parseObject(depth: Int, containerDepth: Int) throws -> LoomAssetValue {
            if scanner.take(0x7d) { return .record([:]) }
            var dict: [String: LoomAssetValue] = [:]
            let childDepth = depth &- 1
            let nextContainer = containerDepth &+ 1
            while true {
                guard let key = scanner.readString() else { throw Failure.malformed }
                let repeated = dict.index(forKey: key) != nil
                if uniqueKeys && repeated { throw Failure.malformed }
                guard scanner.consumeMemberSeparator() else { throw Failure.malformed }
                let value = try parseValue(depth: childDepth, containerDepth: nextContainer)
                if !repeated { dict[key] = value }
                guard let ended = scanner.consumeContainerEnd(0x7d, allowTrailingComma: true) else { throw Failure.malformed }
                if ended { return .record(dict) }
            }
        }

        private mutating func parseArray(depth: Int, containerDepth: Int) throws -> LoomAssetValue {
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
