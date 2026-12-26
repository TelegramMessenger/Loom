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
}
