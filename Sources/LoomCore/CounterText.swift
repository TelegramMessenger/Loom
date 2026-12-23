import Foundation

public enum LoomCounterText {
    public struct Segment: Equatable {
        public let text: String
        public let numeric: Bool

        public init(text: String, numeric: Bool) {
            self.text = text
            self.numeric = numeric
        }
    }

    public struct Match {
        public private(set) var source: [Int] = []
        public private(set) var same: [Bool] = []
        public private(set) var removed: [Int] = []

        public init(_ old: [String], _ new: [String]) {
            let o = old.count, n = new.count
            var prefix = 0
            while prefix < min(o, n), old[prefix] == new[prefix] { prefix += 1 }
            var suffix = 0
            while suffix < min(o, n) - prefix, old[o - 1 - suffix] == new[n - 1 - suffix] { suffix += 1 }
            source = [Int](repeating: -1, count: n)
            same = [Bool](repeating: false, count: n)
            var hit = [Bool](repeating: false, count: o)
            var hits = 0
            for j in 0..<n {
                let i: Int
                if j < prefix { i = j } else if j >= n - suffix { i = j - n + o } else { i = j + o - n }
                guard i >= 0, i < o, j < prefix || j >= n - suffix || i >= prefix else { continue }
                if !hit[i] { hit[i] = true; hits += 1 }
                source[j] = i
                same[j] = old[i] == new[j]
            }
            if hits < o {
                removed.reserveCapacity(o - hits)
                for i in 0..<o where !hit[i] { removed.append(i) }
            }
        }

        public func kept(_ j: Int) -> Int? { source[j] >= 0 && same[j] ? source[j] : nil }
        public func replaced(_ j: Int) -> Int? { source[j] >= 0 && !same[j] ? source[j] : nil }

        public var kept: [Int: Int] { Dictionary(uniqueKeysWithValues: source.indices.compactMap { j in kept(j).map { (j, $0) } }) }
        public var replaced: [Int: Int] { Dictionary(uniqueKeysWithValues: source.indices.compactMap { j in replaced(j).map { (j, $0) } }) }
    }

    private static func decimal(_ ch: Character) -> Int? {
        if let byte = ch.asciiValue { return (48...57).contains(byte) ? Int(byte) - 48 : nil }
        guard ch.unicodeScalars.count == 1, ch.unicodeScalars.first?.properties.generalCategory == .decimalNumber else { return nil }
        return ch.wholeNumberValue
    }

    public static func segments(_ text: String, count: String) -> [Segment] {
        var out: [Segment] = []
        if !count.isEmpty, count == text {
            out.reserveCapacity(text.utf8.count)
            for ch in text {
                let t = String(ch)
                out.append(Segment(text: t, numeric: decimal(ch) != nil))
            }
            return out
        }
        if !count.isEmpty, let r = text.range(of: count) {
            out.append(Segment(text: String(text[..<r.lowerBound]), numeric: false))
            for ch in text[r] {
                let t = String(ch)
                out.append(Segment(text: t, numeric: decimal(ch) != nil))
            }
            out.append(Segment(text: String(text[r.upperBound...]), numeric: false))
        } else {
            out.append(Segment(text: text, numeric: false))
        }
        return out.filter { !$0.text.isEmpty }
    }

    public static func numericValue(_ segments: [Segment]) -> Decimal {
        let point = decimalPoint(segments)
        var digits = ""
        for (index, segment) in segments.enumerated() {
            if segment.numeric {
                for ch in segment.text {
                    guard let digit = decimal(ch) else { return 0 }
                    digits += String(digit)
                }
            } else if index == point {
                digits += "."
            }
        }
        let value = Decimal(string: String(digits.prefix(18))) ?? 0
        let first = segments.firstIndex(where: \.numeric) ?? segments.endIndex
        let prefix = segments[..<first].map(\.text).joined()
        let signed = prefix.reversed().drop(while: \.isCurrencySymbol)
        guard let sign = signed.first, sign == "-" || sign == "\u{2212}" else { return value }
        if let before = signed.dropFirst().first, before.isLetter || before.isNumber { return value }
        return -value
    }

    private static func decimalPoint(_ segments: [Segment]) -> Int? {
        let separators = segments.indices.dropFirst().dropLast().filter {
            (segments[$0].text == "." || segments[$0].text == ",") && segments[$0 - 1].numeric && segments[$0 + 1].numeric
        }
        guard let last = separators.last,
              separators.filter({ segments[$0].text == segments[last].text }).count == 1 else { return nil }
        let fractionDigits = segments[(last + 1)...].prefix(while: \.numeric).count
        let zeroWhole = segments[last - 1].text.first.flatMap(decimal) == 0 && (last < 2 || !segments[last - 2].numeric)
        return fractionDigits != 3 || zeroWhole ? last : nil
    }
}
