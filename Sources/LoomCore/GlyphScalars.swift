public enum LoomGlyphScalars {
    public static let maxPerString = 16
    public static let maxPerScene = 64
    public static let maxScanned = 256

    public static let blocks: [(name: String, range: ClosedRange<UInt32>)] = [
        ("Latin-1", 0x00A1...0x00AC),
        ("Latin-1", 0x00AE...0x00FF),
        ("punctuation", 0x2010...0x2027),
        ("punctuation", 0x2030...0x205E),
        ("currency", 0x20A0...0x20C0),
        ("letterlike symbols", 0x2100...0x214F),
        ("arrows", 0x2190...0x21FF),
        ("math operators", 0x2200...0x22FF),
        ("box drawing", 0x2500...0x257F),
        ("block elements", 0x2580...0x259F),
        ("geometric shapes", 0x25A0...0x25FF),
        ("miscellaneous symbols", 0x2600...0x26FF),
        ("dingbats", 0x2700...0x27BF),
        ("braille", 0x2800...0x28FF),
    ]

    public static func isASCII(_ value: UInt32) -> Bool { value >= 32 && value < 127 }

    public static func allowed(_ value: UInt32) -> Bool {
        guard value >= 0xA1, value <= 0x28FF else { return false }
        for block in blocks where block.range.contains(value) { return true }
        return false
    }

    static func isEmojiPart(_ v: UInt32) -> Bool {
        v >= 0x1F000 || v == 0xFE0F || v == 0xFE0E || v == 0x200D || v == 0x20E3 || (0x2B00...0x2BFF).contains(v) || (0x3030...0x303D).contains(v)
    }

    public static var summary: String {
        var names: [String] = []
        for block in blocks where !names.contains(block.name) { names.append(block.name) }
        return "ASCII or Unicode symbols (" + names.joined(separator: ", ") + ")"
    }

    public static func rejection(_ s: String, maxGlyphs: Int = maxPerString) -> String? {
        var count = 0
        var ink = false
        for scalar in s.unicodeScalars {
            let v = scalar.value
            if !isASCII(v) && !allowed(v) {
                let hex = String(v, radix: 16, uppercase: true)
                let code = "U+" + String(repeating: "0", count: max(0, 4 - hex.count)) + hex
                if isEmojiPart(v) {
                    return "\(code) is an emoji or part of one; glyphs are \(summary), never emoji"
                }
                return "\(code) is not a glyph Loom draws; glyphs are \(summary)"
            }
            count += 1
            if v != 32 { ink = true }
            if count > maxGlyphs { return "at most \(maxGlyphs) glyphs" }
        }
        if count == 0 || !ink { return "at least one glyph that is not a space" }
        return nil
    }

    public static func extended(in s: String) -> [UInt32] {
        var out: [UInt32] = []
        var scanned = 0
        for scalar in s.unicodeScalars {
            scanned += 1
            if scanned > maxScanned { break }
            let v = scalar.value
            if allowed(v) && !out.contains(v) { out.append(v) }
        }
        return out
    }
}
