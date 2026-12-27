@testable import LoomSpelling
import XCTest

final class SpellingSimilarityTests: XCTestCase {
    private struct Simple {
        let dictionary: LoomSpellingDictionary
        let wanted: [UInt16]

        func nearest(_ limit: Int, unlike: Set<[UInt16]>) -> (words: [[UInt16]], left: Int) {
            let reach = min(4, max(1, (wanted.count + 1) / 3))
            var best: [(word: [UInt16], cost: Int)] = [], seen = unlike, left = 6_000, form: [UInt16] = []
            func fits(_ length: Int) -> Bool { abs(length - wanted.count) <= reach }
            func offer(_ word: [UInt16]) {
                left -= 1
                guard fits(word.count), let cost = distance(word, within: reach * 5), seen.insert(word).inserted else { return }
                let place = best.firstIndex { $0.cost > cost } ?? best.count
                guard place < limit else { return }
                best.insert((word, cost), at: place)
                if best.count > limit { best.removeLast() }
            }
            for root in roots() {
                let word = Array(dictionary.words[root])
                offer(word)
                for flag in dictionary.flags.flags(dictionary.words.flags(root)) {
                    for index in dictionary.rules.suffixes.byFlag[flag] ?? [] where left > 0 {
                        let affix = dictionary.rules.suffixes.affixes[index]
                        guard fits(word.count - affix.strip.count + affix.add.count), dictionary.rules.suffixes.appendAdded(index, to: word, into: &form) else { continue }
                        offer(form)
                    }
                }
                if left <= 0 { break }
            }
            return (best.map(\.word), left)
        }

        func roots() -> [Int] {
            let letters = Set(wanted.map { $0 & 63 }), pairs = Set(zip(wanted, wanted.dropFirst()).map { [$0, $1] })
            var ranked: [(word: Int, score: Int)] = [], floor = 0
            for index in 0 ..< dictionary.words.count {
                let word = dictionary.rules.letters.lower(Array(dictionary.words[index]))
                guard word.count <= wanted.count + 3, word.count + 8 >= wanted.count, !dictionary.flags.contains(dictionary.words.flags(index), SpellingFlagSets.hidden),
                      Set(word.map { $0 & 63 }).subtracting(letters).count <= 2 else { continue }
                let start = zip(word, wanted).prefix { $0 == $1 }.count, shared = zip(word, word.dropFirst()).filter { pairs.contains([$0, $1]) }.count
                let score = (shared * 3 + start) * 4 - abs(word.count - wanted.count) * 2 - max(0, word.count - wanted.count) * 2
                guard score > floor else { continue }
                ranked.append((index, score))
                if ranked.count >= 320 {
                    ranked = Array(sorted(ranked).prefix(80))
                    floor = ranked.last?.score ?? 0
                }
            }
            return sorted(ranked).prefix(80).map(\.word)
        }

        private func sorted(_ ranked: [(word: Int, score: Int)]) -> [(word: Int, score: Int)] {
            ranked.sorted { $0.score == $1.score ? $0.word < $1.word : $0.score > $1.score }
        }

        private func distance(_ raw: [UInt16], within limit: Int) -> Int? {
            let word = dictionary.rules.letters.lower(raw)
            var rows = [(0 ... word.count).map { $0 * 4 }]
            for (i, letter) in wanted.enumerated() {
                var next = [(i + 1) * 4]
                for (j, other) in word.enumerated() {
                    var cost = min(rows[i][j] + (letter == other ? 0 : 5), rows[i][j + 1] + 4, next[j] + 4)
                    if i > 0, j > 0, letter == word[j - 1], wanted[i - 1] == other { cost = min(cost, rows[i - 1][j - 1] + 4) }
                    next.append(cost)
                }
                rows.append(next)
            }
            guard let cost = rows.last?.last, cost <= limit else { return nil }
            return cost * 2 + (word.first == wanted.first ? 0 : 3)
        }
    }

    private var dice = SpellingIndexTests.Dice(state: 0x5EED)

    private func word(_ letters: [Character], _ length: Range<Int>) -> String {
        String((0 ..< dice.number(length)).map { _ in letters[dice.number(0 ..< letters.count)] })
    }

    @discardableResult
    private func same(_ dictionary: LoomSpellingDictionary, _ wanted: [UInt16], _ limit: Int, unlike: Set<[UInt16]> = [], _ message: String = "", file: StaticString = #filePath, line: UInt = #line) -> (words: [[UInt16]], left: Int) {
        let simple = Simple(dictionary: dictionary, wanted: wanted).nearest(limit, unlike: unlike)
        XCTAssertEqual(SpellingSimilarity(dictionary, wanted).nearest(limit, unlike: unlike), simple.words, message, file: file, line: line)
        return simple
    }

    private func compare(_ head: String, _ alphabet: String, words count: Int, typed: Int, file: StaticString = #filePath, line: UInt = #line) throws -> Int {
        let letters = Array(alphabet), endings = (0 ..< 5).map { _ in "SFX S 0 \(word(letters, 1 ..< 4)) ." }.joined(separator: "\n")
        let list = (0 ..< count).map { _ in word(letters, 3 ..< 10) }
        let dictionary = try SpellingSamples.dictionary("SET UTF-8\n\(head)SFX S Y 5\n\(endings)\n", "\(count)\n\(list.map { $0 + ["", "/S"][dice.number(0 ..< 2)] }.joined(separator: "\n"))\n")
        var found = 0
        for _ in 0 ..< typed {
            var mistake = Array(list[dice.number(0 ..< count)]) + word(letters, 1 ..< 3)
            mistake.swapAt(dice.number(0 ..< mistake.count), dice.number(0 ..< mistake.count))
            let wanted = dictionary.rules.letters.lower(Array(String(mistake).utf16)), limit = dice.number(0 ..< 6)
            let first = same(dictionary, wanted, limit, file: file, line: line).words
            same(dictionary, wanted, limit, unlike: Set(first.prefix(2)), file: file, line: line)
            found += first.count
        }
        return found
    }

    func testTheNearestFormsAndTheirOrderAreThoseOfTheSimpleCalculation() throws {
        for _ in 0 ..< 3 {
            XCTAssertGreaterThan(try compare("", "abst", words: 700, typed: 20), 10)
            XCTAssertGreaterThan(try compare("", "abcdefghijklmnopABCD-'", words: 700, typed: 20), 10)
            XCTAssertGreaterThan(try compare("", "привет", words: 300, typed: 20), 10)
        }
    }

    func testTurkishSharpSAndLettersWithoutAShortSmallFormAreComparedAsBefore() throws {
        for head in ["", "LANG tr_TR\n"] {
            for alphabet in ["iIıİs", "ßẞsSaA", "KkÅåſs", "ếẾệỆa", "აᲐბᲑ", "\u{5FF}\u{600}\u{601}a", "𐐀𐐨a"] {
                XCTAssertGreaterThan(try compare(head, alphabet, words: 400, typed: 8), 10, head + alphabet)
            }
        }
    }

    func testAWordWithThreeOtherLettersIsNotOffered() throws {
        let dictionary = try SpellingSamples.dictionary("SET UTF-8\n", "1\nabcdefghijklm\n")
        XCTAssertEqual(SpellingSimilarity(dictionary, Array("xbcdefyhijklm".utf16)).nearest(1, unlike: []), [Array("abcdefghijklm".utf16)])
        XCTAssertEqual(SpellingSimilarity(dictionary, Array("xbcdefyhijkzm".utf16)).nearest(1, unlike: []), [])
    }

    func testTheLimitOnTheFormsIsReachedAtTheSamePlace() throws {
        let endings = (0 ..< 200).map { _ in "SFX S 0 \(word(Array("abst"), 1 ..< 4)) ." }.joined(separator: "\n")
        let list = (0 ..< 200).map { _ in word(Array("abst"), 4 ..< 8) + "/S" }.joined(separator: "\n")
        let dictionary = try SpellingSamples.dictionary("SET UTF-8\nSFX S Y 200\n\(endings)\n", "200\n\(list)\n")
        var reached = 0
        for _ in 0 ..< 12 {
            if same(dictionary, Array(word(Array("abst"), 7 ..< 10).utf16), 300).left <= 0 { reached += 1 }
        }
        XCTAssertGreaterThan(reached, 6)
    }

    func testRepeatedBigramsCrossLengthTiesAndEdgeLengthsMatchSimple() throws {
        var list: [String] = []
        let bases = ["ababab", "bababa", "banana", "anana", "aaaaaa", "aaaaaaa", "aaabaa", "ababa", "baban", "nanana"]
        for i in 0 ..< 220 {
            let base = bases[i % bases.count]
            let tail = String(repeating: i % 2 == 0 ? "a" : "b", count: i % 4)
            list.append(i % 7 == 0 ? base.uppercased() + tail : base + tail)
        }
        let dictionary = try SpellingSamples.dictionary("SET UTF-8\n", "\(list.count)\n\(list.joined(separator: "\n"))\n")
        for query in ["", "a", "ab", "ababab", "banana", "aaaaaa", "bababan", "abxaba", String((0 ..< 70).map { Character(UnicodeScalar(0x61 + ($0 % 26))!) })] {
            same(dictionary, dictionary.rules.letters.lower(Array(query.utf16)), 8, query)
        }
        let many = String((0 ..< 70).map { Character(UnicodeScalar(0x410 + $0)!) })
        let wideDict = try SpellingSamples.dictionary("SET UTF-8\n", "3\n\(many)\n\(String(many.dropLast()))\nAbCdEf\n")
        same(wideDict, wideDict.rules.letters.lower(Array(many.utf16)), 4)
    }
}
