import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class RegexCategoryTests: XCTestCase {
    func testEveryScalarOfTheBasicPlaneFallsInItsGeneralCategory() {
        var counts = [0, 0, 0]
        for code in 0 ... 0x1FFFF as ClosedRange<UInt32> {
            guard let scalar = Unicode.Scalar(code) else { continue }
            let expected: Int?
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: expected = 0
            case .nonspacingMark, .spacingMark, .enclosingMark: expected = 1
            case .decimalNumber, .letterNumber, .otherNumber: expected = 2
            default: expected = nil
            }
            for (i, category) in [LoomRegex.Categories.letter, .mark, .number].enumerated() {
                let found = category.contains(code)
                if found != (expected == i) { return XCTFail("U+\(String(code, radix: 16)) in class \(i): \(found)") }
                if found { counts[i] += 1 }
            }
        }
        XCTAssertTrue(counts.allSatisfy { $0 > 500 }, "\(counts)")
    }

    func testClassesAloneInBracketsAndInverted() {
        func match(_ text: String, _ pattern: String) -> Bool? { LoomRegex.matches(text, pattern: pattern) }
        for word in ["Ünïcode", "Привет", "مرحبا", "王小明"] { XCTAssertEqual(match(word, "^\\p{L}+$"), true, word) }
        XCTAssertEqual(match("e\u{301}", "^\\p{L}+$"), false)
        XCTAssertEqual(match("e\u{301}", "^\\p{L}\\p{M}$"), true)
        XCTAssertEqual(match("٣٤½", "^\\p{N}+$"), true)
        XCTAssertEqual(match("a_1-ж", "^[\\p{L}\\p{N}_-]+$"), true)
        XCTAssertEqual(match("a b", "^[\\p{L}\\p{N}_-]+$"), false)
        XCTAssertEqual(match("🙂 —", "^[^\\p{L}\\p{N}]+$"), true)
        XCTAssertEqual(match("!?", "^\\P{L}+$"), true)
        XCTAssertEqual(match("a", "\\P{L}"), false)
        for bad in ["\\p", "\\p{", "\\p{Z}", "\\p{L", "\\p{Lu}", "\\pL", "[\\p{L}-z]", "[a-\\p{L}]", "[\\P{L}]", "\\p{}"] { XCTAssertNil(match("a", bad), bad) }
        XCTAssertEqual(LoomRegex.filter("[\\p{L}]").map { LoomRegex.matches("Привет", program: $0) }, true)
    }

    func testTrimmingEqualsTrimmingCharactersInTheInvertedAlphanumerics() throws {
        let doc = try LoomCompiler.compile(#"""
        state out = nil
        on run(arg) { out = map(arg, s => regexExtract(s, "[\\p{L}\\p{M}\\p{N}]((.|\\n|\\r)*[\\p{L}\\p{M}\\p{N}])?") ?? "") }
        Text("")
        """#)
        let runtime = LoomRuntime(document: doc, trust: .app)
        let cores = ["hello", "two words", "Привет, мир", "Ёжик №5", "مرحبا بك", "مُحَمَّد", "e\u{301}", "a\u{323}\u{301}b", "٣ كتب", "x", "王小明", "𐐀", "line\nbreak"]
        let edges = ["", " ", "--", "!?", "\n\t", "🙂", "«", "»…", "_", "\u{200D}", "\u{301}"]
        let inputs = cores.flatMap { core in edges.flatMap { a in edges.map { a + core + $0 } } } + edges
        #if os(Linux) || os(Windows)
        let expected = inputs.map { input -> Value in
            let scalars = input.unicodeScalars
            let keep = CharacterSet.alphanumerics.contains
            guard let start = scalars.firstIndex(where: keep), let end = scalars.lastIndex(where: keep) else { return .string("") }
            return .string(String(scalars[start...end]))
        }
        #else
        let expected = inputs.map { Value.string($0.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)) }
        #endif
        _ = runtime.handle("run", [.list(inputs.map { .string($0) })])
        let actual = runtime.value(of: "out")?.asList ?? []
        XCTAssertEqual(actual.count, expected.count)
        for (i, value) in actual.enumerated() where value != expected[i] { XCTFail("\(inputs[i].debugDescription): \(value) is not \(expected[i])") }
    }

    func testHostilePatternsKeepTheSameLimits() {
        XCTAssertNil(LoomRegex.matches("a", pattern: String(repeating: "\\p{L}?", count: 22)), "patterns stay within 128 bytes")
        XCTAssertNil(LoomRegex.matches(String(repeating: "ж", count: 2100), pattern: "\\p{L}"), "inputs stay within 4096 bytes")
        let long = String(repeating: "ж", count: 800)
        let nested = "((\\p{L}+)+)+!"
        XCTAssertEqual(LoomRegex.matches(long, pattern: nested), false)
        let start = ProcessInfo.processInfo.systemUptime
        for _ in 0 ..< 20 { _ = LoomRegex.findAll(long, pattern: nested) }
        XCTAssertLessThan((ProcessInfo.processInfo.systemUptime - start) / 20, 0.25)
        XCTAssertEqual([LoomRegex.patternLimit, LoomRegex.inputLimit, LoomRegex.workLimit, LoomRegex.maxMatches], [128, 4_096, 65_536, 64])
    }
}
