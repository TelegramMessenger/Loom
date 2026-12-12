import LoomCore
@testable import LoomTools
import XCTest

final class DemoValuePreviewTests: XCTestCase {
    private func check(_ value: Value, limits: [Int]) {
        let literal = value.literal
        for limit in limits {
            let actual = value.literalPrefix(limit)
            XCTAssertTrue(actual.utf8.elementsEqual(literal.prefix(limit).utf8), "Limit \(limit)")
        }
    }

    func testEveryCutInNestedLiteralsMatchesTheFullText() {
        let entries: [Value] = [
            .null, .bool(true), .int(.min), .double(-0.0), .list([]), .record(LoomRecord()),
            .string("quotes \" and \\ and \n and \r\n"), .spans(LoomParsedSpans(plain: "a 👩🏽‍🚀 b")),
            .record(["z": .list([.bool(false), .string("Cafe\u{301}")]), "a\"b": .string("\u{301}\u{600}")])
        ]
        for value in [Value.list(entries), .record(["items": .list(entries), "count": .int(entries.count)])] {
            check(value, limits: Array(0...value.literal.count + 1))
        }
    }

    func testStoreAndSourceLimitsCountCharactersAcrossNestedValues() {
        let items = (0..<150).map { i in
            Value.record(["label": .string("e\u{301} 🌿 👩🏽‍🚀 \n\(i)"), "index": .int(i)])
        }
        let limits = [1, 2, 89, 90, 91, 279, 280, 281, 399, 400, 401]
        check(.list(items), limits: limits)
        check(.record(["a": .list(items), "b": .null]), limits: limits)
        check(.list([.list(items), .list(items)]), limits: limits)
        check(.string(String(repeating: "🏳️‍🌈\\\"\n", count: 160)), limits: limits)
        check(.list((0..<250).map(Value.int)), limits: limits)
        check(.record([String(repeating: "e\u{301}", count: 300): .list(items)]), limits: limits)
    }
}
