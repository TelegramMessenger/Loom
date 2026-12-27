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

    func testWordsKeepTheirPlacesInTheText() throws {
        let texts = ["", " ", "a", "hello, wrold", "👍🏽 привет", "машина-лапма и т.д. «кавычки»", "me@example.com ~/one and/or", "caf\u{65}\u{301} мо\u{438}\u{306} שלום", String(repeating: "one два ", count: 20_000)]
        for text in texts { XCTAssertEqual(try ask(text).numbers(), places(text), String(text.prefix(40))) }
    }

    func testEveryLetterOfUnicode16IsReadAsInSwift() throws {
        let known = (0 ... UInt16.max).compactMap(Unicode.Scalar.init).filter { ($0.properties.age?.major ?? .max) <= 16 }
        let text = known.map { "ab\($0)ab ab.\($0)ab" }.joined(separator: " ")
        XCTAssertGreaterThan(known.count, 50_000)
        XCTAssertEqual(try ask(text).numbers(), places(text))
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
}
