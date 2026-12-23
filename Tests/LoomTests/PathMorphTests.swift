import LoomCore
import XCTest

final class PathMorphTests: XCTestCase {
    private func start(_ shown: String?, _ path: String) -> String? {
        LoomPathMorph.start(from: shown, to: path) { $0.filter(\.isLetter) }
    }

    func testAChangedPathStartsAtTheOneShown() {
        XCTAssertEqual(start("M0 L5 Z", "M0 L9 Z"), "M0 L5 Z")
    }

    func testNothingMorphsWithoutAShownPathOrAChange() {
        XCTAssertNil(start(nil, "M0 L9 Z"))
        XCTAssertNil(start("M0 L9 Z", "M0 L9 Z"))
    }

    func testAPathWithOtherCommandsSwitches() {
        XCTAssertNil(start("M0 L5 Z", "M0 L5 L9 Z"))
        XCTAssertNil(start("", "M0 L9 Z"))
    }
}
