@testable import LoomCore
import XCTest

final class FormatNumberIntegerTests: XCTestCase {
    private func digits(_ value: Value) -> String? {
        guard let text = LoomLibraries.standard.callPure("format.number", [value]).asString else { return nil }
        return String(text.filter(\.isNumber).compactMap { $0.wholeNumberValue }.map(String.init).joined())
    }

    func testLargeIntegersKeepEveryDigit() {
        XCTAssertEqual(digits(.int(9_007_199_254_740_993)), "9007199254740993")
        XCTAssertEqual(digits(.int(-9_007_199_254_740_993)), "9007199254740993")
        XCTAssertEqual(digits(.int(999_999_999_999_999_999)), "999999999999999999")
    }

    func testIntegersKeepTheDocumentedLimit() {
        for value in [1_000_000_000_000_000_000, -1_000_000_000_000_000_000, Int.max, Int.min] {
            XCTAssertEqual(LoomLibraries.standard.callPure("format.number", [.int(value)]), .null)
        }
        XCTAssertEqual(LoomLibraries.standard.callPure("format.number", [.int(1234)]), LoomLibraries.standard.callPure("format.number", [.double(1234)]))
    }
}
