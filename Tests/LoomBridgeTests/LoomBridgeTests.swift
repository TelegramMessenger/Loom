import CLoomBridge
import Dispatch
import LoomBridge
import LoomSpelling
import XCTest

final class LoomBridgeTests: XCTestCase {
    private func ask(_ text: String) -> LoomBridgeAnswer {
        let letters = Array(text.utf16)
        return loom_spelling_words(letters, letters.count)
    }

    private func places(_ text: String) -> [UInt32] {
        LoomSpellingWord.words(in: text).flatMap { [UInt32($0.range.lowerBound), UInt32($0.range.upperBound)] }
    }

    private func isSpace(_ u: UInt16) -> Bool {
        if u < 0x80 { return u == 0x20 || u >= 0x09 && u <= 0x0D }
        return u == 0x85 || u == 0xA0 || u >= 0x1680 && (u == 0x1680 || u == 0x3000 || u >= 0x2000 && (u <= 0x200A || u == 0x2028 || u == 0x2029 || u == 0x202F || u == 0x205F))
    }

    private func isLetter(_ u: UInt16, _ scalar: Unicode.Scalar) -> Bool {
        if u < 0x80 { return u | 0x20 >= 0x61 && u | 0x20 <= 0x7A }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .nonspacingMark, .spacingMark: return true
        default: return false
        }
    }

    private func isUpper(_ u: UInt16, _ scalar: Unicode.Scalar) -> Bool {
        if u == 0x130 { return true }
        let mapped = scalar.properties.lowercaseMapping.utf16
        return mapped.count == 1 && mapped.first != u
    }

    private func expectedUnicode16Places(_ known: [Unicode.Scalar]) -> [UInt32] {
        var out: [UInt32] = []
        out.reserveCapacity(known.count * 6)
        var offset: UInt32 = 0
        for scalar in known {
            let u = UInt16(scalar.value)
            let letter = isLetter(u, scalar)
            let latin = LoomSpellingScript(u) == .latin || u >= 0x300 && u <= 0x36F
            let joiner = u == 0x27 || u == 0x2019 || u == 0x2D || u == 0x2011 || u == 0xAD || u == 0x200C || u == 0x200D
            let code = u >= 0x30 && u <= 0x39 || u == 0x5F
            if isSpace(u) {
                out += [offset, offset + 2, offset + 3, offset + 5, offset + 6, offset + 8, offset + 10, offset + 12]
            } else if u != 0x40, u != 0x23, u != 0x5C {
                if u != 0x2E {
                    if letter {
                        if latin { out += [offset, offset + 5] }
                    } else if joiner {
                        out += [offset, offset + 5]
                    } else if !code {
                        out += [offset, offset + 2, offset + 3, offset + 5]
                    }
                }
                if letter {
                    if isUpper(u, scalar) {
                        out += [offset + 6, offset + 8]
                        if latin { out += [offset + 9, offset + 12] }
                    }
                } else if code {
                    out += [offset + 6, offset + 8]
                } else {
                    out += [offset + 6, offset + 8, offset + 10, offset + 12]
                }
            }
            offset += 13
        }
        return out
    }

    func testWordsKeepTheirPlacesInTheText() throws {
        let cases: [(String, [UInt32])] = [
            ("", []),
            (" ", []),
            ("a", []),
            ("hello, wrold", [0, 5, 7, 12]),
            ("👍🏽 привет", [5, 11]),
            ("машина-лапма и т.д. «кавычки»", [0, 12, 21, 28]),
            ("me@example.com ~/one and/or", [21, 24, 25, 27]),
            ("caf\u{65}\u{301} мо\u{438}\u{306} שלום", [0, 5, 6, 10, 11, 15]),
        ]
        for (text, expected) in cases {
            XCTAssertEqual(try ask(text).numbers(), expected, text)
            XCTAssertEqual(places(text), expected, text)
        }
        let long = String(repeating: "one два ", count: 20_000)
        let expected = (0 ..< 20_000).flatMap { index -> [UInt32] in
            let at = UInt32(index * 8)
            return [at, at + 3, at + 4, at + 7]
        }
        XCTAssertEqual(try ask(long).numbers(), expected)
        XCTAssertEqual(places(long), expected)
    }

    func testEveryLetterOfUnicode16IsReadAsInSwift() throws {
        let known = (0 ... UInt16.max).compactMap(Unicode.Scalar.init).filter { ($0.properties.age?.major ?? .max) <= 16 }
        let text = known.map { "ab\($0)ab ab.\($0)ab" }.joined(separator: " ")
        XCTAssertGreaterThan(known.count, 50_000)
        XCTAssertEqual(try ask(text).numbers(), expectedUnicode16Places(known))
    }

    func testAnAnswerIsReadWholeAndFreedOnce() throws {
        let answer = ask("one two")
        XCTAssertEqual([UInt64(answer.length), UInt64(answer.state)], [16, UInt64(LOOM_BRIDGE_DONE)])
        for length in [0, 15, 17] {
            var buffer = [UInt8](repeating: 7, count: length)
            XCTAssertFalse(loom_bridge_read(answer.id, &buffer, length))
            XCTAssertEqual(buffer, Array(repeating: 7, count: length))
        }
        XCTAssertEqual(try answer.numbers(), [0, 3, 4, 7])
        XCTAssertFalse(loom_bridge_free(answer.id))
        XCTAssertThrowsError(try answer.bytes()) { XCTAssertEqual($0 as? LoomBridgeError, .failed) }
    }

    private func numbers(in bytes: [UInt8]) -> [UInt32] {
        stride(from: 0, to: bytes.count - 3, by: 4).map { at in (0 ..< 4).reduce(0) { $0 | UInt32(bytes[at + $1]) << (8 * $1) } }
    }

    func testNumbersAreTheWholeWordsOfTheBytes() throws {
        for length in Array(0 ... 9) + [254, 255] {
            let input = (0 ..< length).map { UInt8(truncatingIfNeeded: ($0 + length) &* 0x9E37_79B9 >> 13) }
            let stored = [1, UInt8(length), 0, ~UInt8(length), 0xFF] + input
            XCTAssertEqual(try loom_wire_bytes_unpack(LOOM_WIRE_BYTES_DEFLATE, stored, stored.count, length).numbers(), numbers(in: input))
        }
        XCTAssertEqual(try loom_3d_card_grid(3).numbers(), numbers(in: try loom_3d_card_grid(3).bytes()))
    }

    func testARefusalAndAPanicAreErrors() {
        for (state, error) in [(LOOM_BRIDGE_REFUSED, LoomBridgeError.refused), (LOOM_BRIDGE_FAILED, .failed)] {
            XCTAssertThrowsError(try LoomBridgeObject(LoomBridgeAnswer(id: 0, length: 0, state: state))) { XCTAssertEqual($0 as? LoomBridgeError, error) }
        }
    }

    func testAnswersOfManyThreadsStayApart() {
        DispatchQueue.concurrentPerform(iterations: 200) { index in
            let text = String(repeating: "word ", count: index)
            XCTAssertEqual(try? ask(text).numbers().count, index * 2)
        }
    }

    private func radial(_ kind: UInt32, _ model: inout [Double], at time: Double = 0, glyph: Double = 0) -> UInt32 {
        loom_radial_change(kind, time, glyph, 0.5, LOOM_RADIAL_ANIMATED, &model, model.count)
    }

    func testARadialModelOfAnotherSizeOrWithAnUnknownGlyphIsRefused() {
        let size = MemoryLayout<LoomRadialModel>.size / MemoryLayout<Double>.size
        for length in [0, 1, size - 1, size + 1] {
            var model = [Double](repeating: 7, count: length)
            XCTAssertEqual(radial(LOOM_RADIAL_START, &model), LOOM_BRIDGE_REFUSED)
            XCTAssertEqual(model, Array(repeating: 7, count: length))
        }
        var model = [Double](repeating: 0, count: size)
        XCTAssertEqual(radial(LOOM_RADIAL_START, &model), LOOM_BRIDGE_DONE)
        let made = model
        for (kind, glyph) in [(9, 0), (LOOM_RADIAL_SET, -1), (LOOM_RADIAL_SET, 0.5), (LOOM_RADIAL_SET, .nan), (LOOM_RADIAL_SET, .infinity)] {
            XCTAssertEqual(radial(kind, &model, glyph: glyph), LOOM_BRIDGE_REFUSED)
            XCTAssertEqual(model, made)
        }
    }

    func testRadialFramesFitTheirStructAndTakeAnyTime() {
        var model = [Double](repeating: 0, count: MemoryLayout<LoomRadialModel>.size / MemoryLayout<Double>.size)
        XCTAssertEqual([radial(LOOM_RADIAL_START, &model), radial(LOOM_RADIAL_SET, &model, at: 1, glyph: 1)], [LOOM_BRIDGE_DONE, LOOM_BRIDGE_DONE])
        let size = MemoryLayout<LoomRadialFrame>.size / MemoryLayout<Double>.size
        for (kind, length, answer) in [(LOOM_RADIAL_LATER, size, LOOM_BRIDGE_DONE), (LOOM_RADIAL_LATER, size - 1, LOOM_BRIDGE_REFUSED), (LOOM_RADIAL_TO_THE_END, 7 * size, LOOM_BRIDGE_DONE), (LOOM_RADIAL_TO_THE_END, size, LOOM_BRIDGE_REFUSED), (9, size, LOOM_BRIDGE_REFUSED)] {
            for time in [1.1, .nan, .infinity, -.infinity] {
                var frames = [Double](repeating: 7, count: length)
                let state = loom_radial_frames(kind, time, model, model.count, &frames, length)
                if time == 1.1 { XCTAssertEqual(state, answer) }
                XCTAssertNotEqual(state, LOOM_BRIDGE_FAILED)
                if state == LOOM_BRIDGE_DONE { XCTAssertEqual(frames[0], 1) }
            }
        }
    }

    func testDictionaryOpenCheckAndFreeCrossTheBorderCleanly() throws {
        let affixes = Array("SET UTF-8\nTRY aehlorstw\nSFX S Y 1\nSFX S 0 s .\n".utf8), words = Array("2\nhello\nworld/S\n".utf8)
        let opened = loom_spelling_open(affixes, affixes.count, words, words.count)
        XCTAssertEqual([UInt64(opened.length), UInt64(opened.state)], [2, UInt64(LOOM_BRIDGE_DONE)])
        let kept = try LoomBridgeObject(opened)
        let bad = Array("SET KLINGON\n".utf8)
        XCTAssertThrowsError(try LoomBridgeObject(loom_spelling_open(bad, bad.count, words, words.count))) { XCTAssertEqual($0 as? LoomBridgeError, .refused) }
        XCTAssertTrue(loom_spelling_accepts_one(kept.id, "worlds", 6))
        XCTAssertFalse(loom_spelling_accepts_one(kept.id, "wrold", 5))
        let ids = [kept.id], scripts: [UInt8] = [0], text = Array("hello wrold world-wrold привет".utf16)
        let raw = try loom_spelling_misspellings(ids, scripts, 1, text, text.count).bytes()
        XCTAssertEqual(Array(raw.prefix(3)), [2, 0, 2])
        XCTAssertEqual(numbers(in: Array(raw.dropFirst(3))), [6, 11, 18, 23])
        let badScript: [UInt8] = [99]
        XCTAssertThrowsError(try loom_spelling_misspellings(ids, badScript, 1, text, text.count).bytes()) { XCTAssertEqual($0 as? LoomBridgeError, .refused) }
        let truncated: [UInt16] = [5, 0, 0x61]
        var output: [UInt8] = [0]
        XCTAssertEqual(loom_spelling_accepts(ids, 1, truncated, truncated.count, &output, output.count), LOOM_BRIDGE_REFUSED)
        let packed: [UInt16] = [5, 0, 0x68, 0x65, 0x6C, 0x6C, 0x6F]
        var wrongLength: [UInt8] = [0, 0]
        XCTAssertEqual(loom_spelling_accepts(ids, 1, packed, packed.count, &wrongLength, wrongLength.count), LOOM_BRIDGE_REFUSED)
        XCTAssertEqual(loom_spelling_accepts(ids, 1, packed, packed.count, &output, output.count), LOOM_BRIDGE_DONE)
        XCTAssertEqual(output, [1])
        let around = loom_spelling_surroundings(text, text.count, 8, 8)
        XCTAssertTrue(around.ok)
        XCTAssertEqual(around.start ..< around.end, 6 ..< 11)
    }
}
