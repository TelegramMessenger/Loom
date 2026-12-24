struct SpellingRules: Sendable {
    struct Replacement: Sendable {
        let from: [UInt16]
        let to: [UInt16]
        var atStart = false
        var atEnd = false
    }

    struct Seam: Sendable {
        let end: [UInt16]
        let endFlag: UInt16
        let start: [UInt16]
        let startFlag: UInt16
        let isPlainStem: Bool
        let joined: [UInt16]
    }

    struct Step: Sendable {
        let flag: UInt16
        let isOptional: Bool
        let repeats: Bool
    }

    struct Break: Sendable {
        let letters: [UInt16]
        let place: Place
        enum Place { case start, middle, end }
    }

    static let largestTable = 65_536
    static let largestList = 1_024
    static let longestLine = 512
    static let largestAffixes = 400_000

    var encoding = SpellingEncoding.latin
    var sets = SpellingFlagSets()
    var letters = SpellingLetters(turkic: false)
    var prefixes = SpellingAffixTree(atEnd: false)
    var suffixes = SpellingAffixTree(atEnd: true)

    var ignored: Set<UInt16> = []
    var input = SpellingConversion()
    var output = SpellingConversion()
    var replacements = SpellingReplacements()
    var related = SpellingRelations()
    var tried: [UInt16] = []
    var keys: [UInt16] = []
    var breaks: [Break] = [Break(letters: [0x2D], place: .middle), Break(letters: [0x2D], place: .start), Break(letters: [0x2D], place: .end)]

    var forbidden: UInt16 = 0
    var noSuggest: UInt16 = 0
    var substandard: UInt16 = 0
    var warned: UInt16 = 0
    var forbidsWarned = false
    var needsAffix: UInt16 = 0
    var keepsCase: UInt16 = 0
    var circumfix: UInt16 = 0
    var stripsFully = false
    var checksSharps = false
    var splits = true
    var similar = 4

    var compound: UInt16 = 0
    var compoundFirst: UInt16 = 0
    var compoundMiddle: UInt16 = 0
    var compoundLast: UInt16 = 0
    var onlyInCompound: UInt16 = 0
    var compoundPermit: UInt16 = 0
    var compoundForbid: UInt16 = 0
    var compoundRoot: UInt16 = 0
    var forcesCapital: UInt16 = 0
    var compoundLeast = 3
    var compoundWords = 0
    var syllables = 0
    var vowels: Set<UInt16> = []
    var forbidsRepeated = false
    var forbidsReplaceable = false
    var forbidsCapitals = false
    var forbidsTriple = false
    var simplifiesTriple = false
    var moreSuffixes = false
    var seams: [Seam] = []
    var patterns: [[Step]] = []

    var joins: Bool { compound != 0 || compoundFirst != 0 || compoundLast != 0 || !patterns.isEmpty }

    init?(_ bytes: [UInt8]) {
        guard Self.eachLine(bytes, { readHead($0) }) else { return nil }
        var seen: [String: Int] = [:], left: [[UInt8]: Int] = [:], crosses: [[UInt8]: Bool] = [:]
        let isWhole = Self.eachLine(bytes) { fields in
            let name = String(decoding: fields[0], as: UTF8.self)
            if name == "PFX" || name == "SFX" {
                guard fields.count >= 4 else { return true }
                let key = [fields[0][fields[0].startIndex]] + fields[1]
                if left[key, default: 0] == 0 {
                    left[key] = SpellingFlagSets.number(fields[3]) ?? 0
                    crosses[key] = fields[2].first == 0x59
                } else {
                    left[key, default: 0] -= 1
                    guard prefixes.affixes.count + suffixes.affixes.count < Self.largestAffixes else { return false }
                    addAffix(fields, atEnd: name == "SFX", crosses: crosses[key] ?? false)
                }
                return true
            }
            guard seen[name, default: 0] < Self.largestTable else { return true }
            seen[name, default: 0] += 1
            take(name, fields, isFirst: seen[name] == 1)
            return true
        }
        guard isWhole else { return nil }
        let continued = (prefixes.affixes + suffixes.affixes).reduce(into: Set<UInt32>()) { $0.insert($1.next) }.reduce(into: Set<UInt16>()) { $0.formUnion(sets.flags($1)) }
        prefixes.build(continued: continued)
        suffixes.build(continued: continued)
        replacements.index()
        related.index()
    }

    private mutating func readHead(_ fields: [ArraySlice<UInt8>]) -> Bool {
        guard fields.count > 1 else { return true }
        switch String(decoding: fields[0], as: UTF8.self) {
        case "SET":
            guard let found = SpellingEncoding(String(decoding: fields[1], as: UTF8.self)) else { return false }
            encoding = found
        case "FLAG":
            switch String(decoding: fields[1], as: UTF8.self).lowercased() {
            case "long": sets.kind = .long
            case "num": sets.kind = .number
            case "utf-8": sets.kind = .letter
            default: break
            }
        case "LANG": letters = SpellingLetters(turkic: ["tr", "az", "crh"].contains(String(decoding: fields[1].prefix { $0 != 0x5F && $0 != 0x2D }, as: UTF8.self)))
        case "IGNORE": ignored = Set(encoding.letters(fields[1]))
        default: break
        }
        return true
    }

    private static func eachLine(_ bytes: [UInt8], _ read: ([ArraySlice<UInt8>]) -> Bool) -> Bool {
        var body = bytes[...]
        if body.starts(with: [0xEF, 0xBB, 0xBF]) { body = body.dropFirst(3) }
        while !body.isEmpty {
            let end = body.firstIndex { $0 == 0x0A || $0 == 0x0D } ?? body.endIndex
            let fields = body[..<end].split(maxSplits: 7, whereSeparator: { $0 == 0x20 || $0 == 0x09 })
            body = body[min(end + 1, body.endIndex)...]
            if let first = fields.first, first.first != 0x23, !read(fields) { return false }
        }
        return true
    }

    func word(_ bytes: ArraySlice<UInt8>) -> [UInt16] {
        let word = encoding.letters(bytes)
        return ignored.isEmpty ? word : word.filter { !ignored.contains($0) }
    }

    private static func parts(_ field: ArraySlice<UInt8>) -> (ArraySlice<UInt8>, ArraySlice<UInt8>) {
        var at = field.startIndex
        while at < field.endIndex {
            if field[at] == 0x2F, at == field.startIndex || field[at - 1] != 0x5C { return (field[..<at], field[(at + 1)...]) }
            at += 1
        }
        return (field, [])
    }

    private mutating func addAffix(_ fields: [ArraySlice<UInt8>], atEnd: Bool, crosses: Bool) {
        let (text, flags) = Self.parts(fields[3])
        let strip = fields[2].elementsEqual([0x30]) ? [] : word(fields[2])
        let add = text.elementsEqual([0x30]) ? [] : word(text)
        guard add.count <= SpellingAffixTree.longest, strip.count <= SpellingAffixTree.longest else { return }
        let condition = fields.count > 4 && fields[4].first != 0x23 ? SpellingCondition(encoding.letters(fields[4])) : SpellingCondition([])
        let affix = SpellingAffix(flag: sets.flag(fields[1]), crosses: crosses, strip: strip, add: add, next: sets.set(flags), condition: condition)
        if atEnd { suffixes.append(affix) } else { prefixes.append(affix) }
    }

    private mutating func take(_ name: String, _ fields: [ArraySlice<UInt8>], isFirst: Bool) {
        switch name {
        case "FULLSTRIP": stripsFully = true
        case "CHECKSHARPS": checksSharps = true
        case "NOSPLITSUGS": splits = false
        case "FORBIDWARN": forbidsWarned = true
        case "COMPOUNDMORESUFFIXES": moreSuffixes = true
        case "CHECKCOMPOUNDDUP": forbidsRepeated = true
        case "CHECKCOMPOUNDREP": forbidsReplaceable = true
        case "CHECKCOMPOUNDCASE": forbidsCapitals = true
        case "CHECKCOMPOUNDTRIPLE": forbidsTriple = true
        case "SIMPLIFIEDTRIPLE": simplifiesTriple = true
        default: break
        }
        guard fields.count > 1 else { return }
        let value = fields[1], flag = { [sets] in sets.flag(value) }
        switch name {
        case "AF": if !isFirst { sets.addAlias(value) }
        case "TRY": tried = Array(encoding.letters(value).prefix(Self.longestLine))
        case "KEY": keys = Array(encoding.letters(value).prefix(Self.longestLine))
        case "FORBIDDENWORD": forbidden = flag()
        case "NOSUGGEST": noSuggest = flag()
        case "SUBSTANDARD": substandard = flag()
        case "WARN": warned = flag()
        case "NEEDAFFIX", "PSEUDOROOT": needsAffix = flag()
        case "KEEPCASE": keepsCase = flag()
        case "CIRCUMFIX": circumfix = flag()
        case "COMPOUNDFLAG": compound = flag()
        case "COMPOUNDBEGIN", "COMPOUNDFIRST": compoundFirst = flag()
        case "COMPOUNDMIDDLE": compoundMiddle = flag()
        case "COMPOUNDEND", "COMPOUNDLAST": compoundLast = flag()
        case "ONLYINCOMPOUND": onlyInCompound = flag()
        case "COMPOUNDPERMITFLAG": compoundPermit = flag()
        case "COMPOUNDFORBIDFLAG": compoundForbid = flag()
        case "COMPOUNDROOT": compoundRoot = flag()
        case "FORCEUCASE": forcesCapital = flag()
        case "COMPOUNDMIN": compoundLeast = max(1, SpellingFlagSets.number(value) ?? 3)
        case "COMPOUNDWORDMAX": compoundWords = SpellingFlagSets.number(value) ?? 0
        case "MAXNGRAMSUGS": similar = min(20, SpellingFlagSets.number(value) ?? 4)
        case "COMPOUNDSYLLABLE":
            syllables = SpellingFlagSets.number(value) ?? 0
            if fields.count > 2 { vowels = Set(encoding.letters(fields[2])) }
        case "BREAK":
            if isFirst { breaks = [] } else if breaks.count < Self.largestList / 16 { addBreak(encoding.letters(value)) }
        case "MAP":
            if !isFirst, related.count < Self.largestList { related.append(Array(Self.groups(Array(encoding.letters(value).prefix(Self.longestLine))).prefix(64))) }
        case "REP":
            if !isFirst, fields.count > 2 { addReplacement(encoding.letters(value), encoding.letters(fields[2])) }
        case "ICONV":
            if !isFirst, fields.count > 2 { input.append(conversion(value, fields[2])) }
        case "OCONV":
            if !isFirst, fields.count > 2 { output.append(conversion(value, fields[2])) }
        case "COMPOUNDRULE":
            if !isFirst, patterns.count < Self.largestList { patterns.append(steps(value)) }
        case "CHECKCOMPOUNDPATTERN":
            if !isFirst, fields.count > 2, seams.count < Self.largestList { addSeam(fields) }
        default: break
        }
    }

    private mutating func addBreak(_ letters: [UInt16]) {
        if letters.count > 1, letters[0] == 0x5E {
            breaks.append(Break(letters: Array(letters.dropFirst()), place: .start))
        } else if letters.count > 1, letters[letters.count - 1] == 0x24 {
            breaks.append(Break(letters: Array(letters.dropLast()), place: .end))
        } else {
            breaks.append(Break(letters: letters, place: .middle))
        }
    }

    mutating func addReplacement(_ from: [UInt16], _ to: [UInt16]) {
        let atStart = from.count > 1 && from.first == 0x5E, atEnd = from.count > 1 && from.last == 0x24
        let from = Array(from.dropFirst(atStart ? 1 : 0).dropLast(atEnd ? 1 : 0))
        guard !from.isEmpty, from.count <= SpellingAffixTree.longest, to.count <= SpellingAffixTree.longest else { return }
        replacements.append(Replacement(from: from, to: to.map { $0 == 0x5F ? 0x20 : $0 }, atStart: atStart, atEnd: atEnd))
    }

    private func conversion(_ from: ArraySlice<UInt8>, _ to: ArraySlice<UInt8>) -> Replacement {
        var from = encoding.letters(from)
        let atStart = from.count > 1 && from.first == 0x5F, atEnd = from.count > 1 && from.last == 0x5F
        from = Array(from.dropFirst(atStart ? 1 : 0).dropLast(atEnd ? 1 : 0))
        return Replacement(from: from, to: to.elementsEqual([0x30]) ? [] : encoding.letters(to).map { $0 == 0x5F ? 0x20 : $0 }, atStart: atStart, atEnd: atEnd)
    }

    private static func groups(_ letters: [UInt16]) -> [[UInt16]] {
        var result: [[UInt16]] = [], at = 0
        while at < letters.count {
            if letters[at] == 0x28, let end = letters[at...].firstIndex(of: 0x29) {
                result.append(Array(letters[(at + 1) ..< end]))
                at = end + 1
            } else {
                result.append([letters[at]])
                at += 1
            }
        }
        return result.filter { !$0.isEmpty }
    }

    private func steps(_ bytes: ArraySlice<UInt8>) -> [Step] {
        let units = sets.kind == .letter ? SpellingEncoding.utf8.letters(bytes) : bytes.map(UInt16.init)
        var flags: [(UInt16, UInt16)] = [], at = 0
        while at < units.count, flags.count < 32 {
            if units[at] == 0x28, let end = units[at...].firstIndex(of: 0x29) {
                let inner = units[(at + 1) ..< end]
                flags.append((sets.kind == .letter ? inner.first ?? 0 : sets.flag(ArraySlice(inner.map { UInt8(truncatingIfNeeded: $0) })), 0))
                at = end + 1
            } else if units[at] == 0x2A || units[at] == 0x3F, let last = flags.indices.last {
                flags[last].1 = units[at]
                at += 1
            } else {
                flags.append((units[at], 0))
                at += 1
            }
        }
        return flags.map { Step(flag: $0.0, isOptional: $0.1 != 0, repeats: $0.1 == 0x2A) }
    }

    private mutating func addSeam(_ fields: [ArraySlice<UInt8>]) {
        let (end, endFlag) = Self.parts(fields[1]), (start, startFlag) = Self.parts(fields[2])
        let isPlainStem = end.elementsEqual([0x30])
        let joined = fields.count > 3 && fields[3].first != 0x23 ? encoding.letters(fields[3]) : []
        seams.append(Seam(end: isPlainStem ? [] : encoding.letters(end), endFlag: endFlag.isEmpty ? 0 : sets.flag(endFlag),
                          start: encoding.letters(start), startFlag: startFlag.isEmpty ? 0 : sets.flag(startFlag), isPlainStem: isPlainStem, joined: joined))
    }
}
