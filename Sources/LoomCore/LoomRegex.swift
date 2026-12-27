import CLoomBridge
import Foundation
import LoomBridge

package enum LoomRegex {
    static let patternLimit = 128
    static let inputLimit = 4_096
    static let workLimit = 65_536
    static let maxGroups = 8
    static let maxMatches = 64
    private static let matchKind = -1
    private static let filterKind = -2

    package final class ProgramCache {
        private let lock = NSLock()
        private var programs = Programs()

        package init() {}

        fileprivate func ask<Answer>(_ input: String, _ pattern: String, _ kind: Int, _ call: (UInt64, [UInt8], inout [UInt32]) -> Answer?) -> Answer? {
            guard input.utf8.count <= inputLimit, pattern.utf8.count <= patternLimit else { return nil }
            lock.lock()
            defer { lock.unlock() }
            return programs.ask(input, pattern, kind, call)
        }
    }

    private struct Programs {
        struct Kept {
            let pattern: String
            let isASCII: Bool
            let kind: Int
            let program: LoomBridgeObject?
        }

        static let capacity = 64
        var kept: [Kept] = []
        var oldest = 0
        var text: [UInt8] = []
        var places: [UInt32] = []

        mutating func ask<Answer>(_ input: String, _ pattern: String, _ kind: Int, _ call: (UInt64, [UInt8], inout [UInt32]) -> Answer?) -> Answer? {
            guard let program = kept[place(of: pattern, kind)].program?.id else { return nil }
            guard kind != filterKind else { return call(program, Array(input.utf8), &places) }
            text.removeAll(keepingCapacity: true)
            text.append(contentsOf: input.utf8)
            return call(program, text, &places)
        }

        mutating func place(of pattern: String, _ kind: Int) -> Int {
            let count = pattern.utf8.count
            for at in kept.indices where kept[at].kind == kind && kept[at].pattern.utf8.count == count && kept[at].pattern == pattern {
                if kept[at].isASCII || kept[at].pattern.utf8.elementsEqual(pattern.utf8) { return at }
            }
            let bytes = Array(pattern.utf8)
            let answer = kind == filterKind ? loom_regex_filter(bytes, count) : loom_regex_program(bytes, count, Int64(kind))
            let new = Kept(pattern: pattern, isASCII: bytes.allSatisfy { $0 < 128 }, kind: kind, program: try? LoomBridgeObject(answer))
            guard kept.count == Programs.capacity else {
                kept.append(new)
                return kept.count - 1
            }
            let at = oldest
            kept[at] = new
            oldest = (at + 1) % Programs.capacity
            return at
        }
    }

    package static func matches(_ input: String, pattern: String, cache: ProgramCache? = nil) -> Bool? {
        (cache ?? ProgramCache()).ask(input, pattern, matchKind) { program, text, _ in
            let answer = loom_regex_matches(program, text, text.count)
            return answer < 0 ? nil : answer == 1
        }
    }

    package static func extract(_ input: String, pattern: String, group: Int = 0, cache: ProgramCache? = nil) -> String? {
        guard 0 ... maxGroups ~= group else { return nil }
        return (cache ?? ProgramCache()).ask(input, pattern, group) { program, text, _ in
            let place = loom_regex_extract(program, text, text.count)
            return place == 0 ? nil : part(of: text, place)
        }
    }

    package static func findAll(_ input: String, pattern: String, limit: Int = 32, group: Int = 0, firstMatchOnly: Bool = false, cache: ProgramCache? = nil) -> [String]? {
        guard 0 ... maxGroups ~= group else { return nil }
        return (cache ?? ProgramCache()).ask(input, pattern, group) { program, text, places in
            let most = firstMatchOnly ? 1 : max(1, min(limit, maxMatches))
            if places.isEmpty { places = [UInt32](repeating: 0, count: maxMatches) }
            guard loom_regex_find_all(program, text, text.count, &places, most) == LOOM_BRIDGE_DONE else { return nil }
            let count = places[..<most].firstIndex(of: 0) ?? most
            return places[..<count].map { part(of: text, $0) }
        }
    }

    static func allows(_ input: String, pattern: String, cache: ProgramCache) -> Bool {
        guard input.utf8.count <= inputLimit else { return problem(in: pattern) != nil }
        return cache.ask(input, pattern, filterKind) { program, text, _ in loom_regex_allows(program, text, text.count) == 1 } ?? true
    }

    static func evaluationCost(inputBytes: Int, pattern: String) -> Int {
        guard inputBytes <= inputLimit, pattern.utf8.count <= patternLimit else { return 0 }
        for byte in pattern.utf8 where byte == UInt8(ascii: "{") {
            let pattern = Array(pattern.utf8)
            return loom_regex_cost(inputBytes, pattern, pattern.count)
        }
        let work = (inputBytes + 1) * (pattern.utf8.count + 1)
        return work <= workLimit ? work : 0
    }

    package static func problem(in pattern: String) -> String? {
        guard pattern.utf8.count <= patternLimit else { return "it is longer than \(patternLimit) bytes" }
        let pattern = Array(pattern.utf8)
        return (try? loom_regex_problem(pattern, pattern.count).bytes()).map { String(decoding: $0, as: UTF8.self) }
    }

    private static func part(of text: [UInt8], _ place: UInt32) -> String {
        String(decoding: text[Int(place >> 16) ..< Int(place & 0xFFFF) - 1], as: UTF8.self)
    }
}
