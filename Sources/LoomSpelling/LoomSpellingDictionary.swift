import CLoomBridge
import LoomBridge

public final class LoomSpellingDictionary: Sendable {
    private let object: LoomBridgeObject
    public let wordCount: Int
    let usesMiddleDot: Bool

    var id: UInt64 { object.id }

    public init?(affixes: [UInt8], words source: [UInt8]) {
        let answer = loom_spelling_open(affixes, affixes.count, source, source.count)
        guard let object = try? LoomBridgeObject(answer) else { return nil }
        self.object = object
        wordCount = answer.length
        var dots: UInt8 = 0
        usesMiddleDot = object.use { loom_dictionary_flags($0, [], 0, &dots, 1) == LOOM_BRIDGE_DONE && dots != 0 }
    }

    public func accepts(_ word: String) -> Bool {
        withExtendedLifetime(object) { loom_spelling_accepts_one(id, word, word.utf8.count) }
    }

    public func suggestions(for word: String, limit: Int = 8) -> [String] {
        guard limit > 0 else { return [] }
        let units = Array(word.utf16)
        guard let bytes = withExtendedLifetime(object, { Self.read(loom_spelling_suggestions(id, units, units.count, limit)) }) else { return [] }
        var result: [String] = [], at = 0
        while at + 3 < bytes.count {
            let count = Int(Self.u32(bytes, at))
            at += 4
            guard at + count <= bytes.count else { break }
            result.append(Self.decodeUTF8(bytes, at, count))
            at += count
        }
        return result
    }

    static func accepts(_ dictionaries: [LoomSpellingDictionary], _ words: [String]) -> [Bool] {
        guard !dictionaries.isEmpty, !words.isEmpty else { return Array(repeating: false, count: words.count) }
        let ids = dictionaries.map(\.id), packed = pack(words)
        var output = [UInt8](repeating: 0, count: words.count)
        let state = withExtendedLifetime(dictionaries) {
            loom_spelling_accepts(ids, ids.count, packed, packed.count, &output, output.count)
        }
        guard state == LOOM_BRIDGE_DONE else { return Array(repeating: true, count: words.count) }
        return output.map { $0 != 0 }
    }

    static func read(_ answer: LoomBridgeAnswer) -> [UInt8]? {
        guard answer.state == LOOM_BRIDGE_DONE else { return nil }
        guard answer.id != 0 else { return [] }
        return try? answer.bytes()
    }

    static func pack(_ words: [String]) -> [UInt16] {
        var out: [UInt16] = []
        out.reserveCapacity(words.count * 10)
        for word in words {
            let units = word.utf16, count = UInt32(units.count)
            out.append(UInt16(truncatingIfNeeded: count))
            out.append(UInt16(truncatingIfNeeded: count >> 16))
            out.append(contentsOf: units)
        }
        return out
    }

    static func u16(_ bytes: [UInt8], _ at: Int) -> UInt16 {
        UInt16(bytes[at]) | UInt16(bytes[at + 1]) << 8
    }

    static func u32(_ bytes: [UInt8], _ at: Int) -> UInt32 {
        UInt32(u16(bytes, at)) | UInt32(u16(bytes, at + 2)) << 16
    }

    static func decodeUTF8(_ bytes: [UInt8], _ at: Int, _ count: Int) -> String {
        String(decoding: bytes[at ..< at + count], as: UTF8.self)
    }
}
