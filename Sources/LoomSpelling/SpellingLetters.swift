struct SpellingLetters: Sendable {
    enum Shape { case lower, title, upper, mixed, mixedTitle }

    let turkic: Bool

    private static let cased = 0x600
    private static let lowered = (0 ..< cased).map { folded(UInt16($0), upper: false) }
    private static let raised = (0 ..< cased).map { folded(UInt16($0), upper: true) }

    private static func folded(_ letter: UInt16, upper: Bool) -> UInt16 {
        guard let scalar = Unicode.Scalar(letter) else { return letter }
        let mapped = (upper ? scalar.properties.uppercaseMapping : scalar.properties.lowercaseMapping).utf16
        return mapped.count == 1 ? mapped.first ?? letter : letter
    }

    func lower(_ letter: UInt16) -> UInt16 {
        if letter == 0x49, turkic { return 0x131 }
        if letter == 0x130 { return 0x69 }
        return Int(letter) < Self.cased ? Self.lowered[Int(letter)] : Self.folded(letter, upper: false)
    }

    func upper(_ letter: UInt16) -> UInt16 {
        if letter == 0x69, turkic { return 0x130 }
        return Int(letter) < Self.cased ? Self.raised[Int(letter)] : Self.folded(letter, upper: true)
    }

    func isUpper(_ letter: UInt16) -> Bool { lower(letter) != letter }

    func lower(_ word: [UInt16]) -> [UInt16] { word.map(lower) }

    func upper(_ word: [UInt16]) -> [UInt16] { word.map(upper) }

    func title(_ word: [UInt16]) -> [UInt16] {
        guard let first = word.first else { return word }
        return [upper(first)] + word.dropFirst()
    }

    func untitled(_ word: [UInt16]) -> [UInt16] {
        guard let first = word.first else { return word }
        return [lower(first)] + word.dropFirst()
    }

    func shape<Word: Collection<UInt16>>(_ word: Word) -> Shape {
        var capitals = 0, plain = 0, starts = false
        for (index, letter) in word.enumerated() {
            if isUpper(letter) {
                capitals += 1
                if index == 0 { starts = true }
            } else if upper(letter) == letter {
                plain += 1
            }
        }
        if capitals == 0 { return .lower }
        if capitals == 1, starts { return .title }
        if capitals + plain == word.count { return .upper }
        return starts ? .mixedTitle : .mixed
    }

    static func isLetter(_ letter: UInt16) -> Bool {
        if letter < 0x80 { return letter | 0x20 >= 0x61 && letter | 0x20 <= 0x7A }
        guard let scalar = Unicode.Scalar(letter) else { return false }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .nonspacingMark, .spacingMark: return true
        default: return false
        }
    }

    static func isDigit(_ letter: UInt16) -> Bool { letter >= 0x30 && letter <= 0x39 }

    private static let compositions = Dictionary([0xC0 ..< 0x250, 0x374 ..< 0x3D0, 0x400 ..< 0x500, 0x1E00 ..< 0x2000].joined().compactMap { value in
        Unicode.Scalar(value).map { (String($0), $0) }
    }, uniquingKeysWith: { first, _ in first })

    static func composed(_ word: String) -> String {
        guard word.unicodeScalars.contains(where: { $0.value >= 0x300 && $0.value <= 0x36F }) else { return word }
        var result = String.UnicodeScalarView()
        for scalar in word.unicodeScalars {
            if let last = result.last, scalar.value >= 0x300, scalar.value <= 0x36F, let whole = compositions[String(last) + String(scalar)] {
                result.removeLast()
                result.append(whole)
            } else {
                result.append(scalar)
            }
        }
        return String(result)
    }
}
