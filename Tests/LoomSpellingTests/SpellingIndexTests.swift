import LoomSpelling
import XCTest

final class SpellingIndexTests: XCTestCase {
    struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state
        }

        mutating func number(_ range: Range<Int>) -> Int { Int.random(in: range, using: &self) }

        mutating func word(_ letters: String, _ lengths: Range<Int>) -> [UInt16] {
            let units = Array(letters.utf16)
            return (0 ..< number(lengths)).map { _ in units[number(0 ..< units.count)] }
        }
    }

    private func text(_ word: some Sequence<UInt16>) -> String { String(decoding: Array(word), as: UTF16.self) }

    private struct Ending {
        let flag: Character
        let strip: String
        let add: String
        let last: Set<Character>
        let next: Set<Character>
        let crosses: Bool

        func apply(_ word: String) -> String? {
            guard word.count > strip.count, word.hasSuffix(strip), let letter = word.last, last.contains(letter) else { return nil }
            return word.dropLast(strip.count) + add
        }
    }

    private struct Start {
        let flag: Character
        let add: String
        let next: Set<Character>
        let crosses: Bool
    }

    private func forms(of stem: String, _ flags: Set<Character>, _ endings: [Ending], _ starts: [Start]) -> [String] {
        func ended(by allowed: Set<Character>) -> [(word: String, flags: Set<Character>, crosses: Bool)] {
            endings.filter { allowed.contains($0.flag) }.flatMap { ending -> [(String, Set<Character>, Bool)] in
                guard let one = ending.apply(stem) else { return [] }
                let more = endings.filter { ending.next.contains($0.flag) }.compactMap { other in other.apply(one).map { ($0, flags.union(ending.next).union(other.next), ending.crosses && other.crosses) } }
                return [(one, flags.union(ending.next), ending.crosses)] + more
            }
        }
        var result = [stem] + ended(by: flags).map(\.word)
        for start in starts {
            if flags.contains(start.flag) { result.append(start.add + stem) }
            if start.crosses { result += ended(by: flags.union(start.next)).filter { $0.crosses && $0.flags.contains(start.flag) }.map { start.add + $0.word } }
        }
        return result
    }

    func testARandomDictionaryAcceptsExactlyItsForms() throws {
        var dice = Dice(state: 0xF0F5), known = 0
        for _ in 0 ..< 40 {
            var endings: [Ending] = [], starts: [Start] = [], stems: [String: Set<Character>] = [:]
            for flag in "ABCD" {
                let crosses = dice.number(0 ..< 4) > 0
                for _ in 0 ..< dice.number(1 ..< 5) {
                    let strip = text(dice.word("ab", 0 ..< 2)), last = strip.isEmpty ? Set(text(dice.word("abc", 1 ..< 3))) : Set(strip)
                    endings.append(Ending(flag: flag, strip: strip, add: text(dice.word("abc", 1 ..< 3)), last: last, next: Set(text(dice.word("ABCDPQ", 0 ..< 3))), crosses: crosses))
                }
            }
            for flag in "PQ" { starts.append(Start(flag: flag, add: text(dice.word("abc", 1 ..< 3)), next: Set(text(dice.word("ABCD", 0 ..< 2))), crosses: dice.number(0 ..< 4) > 0)) }
            for _ in 0 ..< 12 { stems[text(dice.word("abc", 1 ..< 5))] = Set(text(dice.word("ABCDPQ", 0 ..< 4))) }
            let forms = Set(stems.flatMap { self.forms(of: $0, $1, endings, starts) })
            func table(_ name: String, _ flag: Character, _ crosses: Bool, _ rows: [String]) -> String {
                "\(name) \(flag) \(crosses ? "Y" : "N") \(rows.count)\n" + rows.map { "\(name) \(flag) \($0)\n" }.joined()
            }
            func flags(_ set: Set<Character>) -> String { set.isEmpty ? "" : "/" + String(set.sorted()) }
            let rules = "ABCD".map { flag in
                let own = endings.filter { $0.flag == flag }
                return table("SFX", flag, own[0].crosses, own.map { "\($0.strip.isEmpty ? "0" : $0.strip) \($0.add)\(flags($0.next)) [\(String($0.last.sorted()))]" })
            } + starts.map { table("PFX", $0.flag, $0.crosses, ["0 \($0.add)\(flags($0.next)) ."]) }
            let dictionary = try SpellingSamples.dictionary("SET UTF-8\n" + rules.joined(), stems.map { "\($0)\(flags($1))\n" }.joined())
            for word in forms.union((0 ..< 800).map { _ in text(dice.word("abc", 1 ..< 9)) }) { XCTAssertEqual(dictionary.accepts(word), forms.contains(word), "\(word)\n\(rules.joined())\(stems)") }
            known += forms.count
        }
        XCTAssertGreaterThan(known, 1_000)
    }
}
