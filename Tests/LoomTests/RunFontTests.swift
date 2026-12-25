import XCTest
@testable import LoomCore

final class RunFontTests: XCTestCase {
    private let base = FontSpec(size: 15, weight: "regular", digits: true)

    private func run(_ change: (inout LoomRun) -> Void = { _ in }) -> LoomRun {
        var run = LoomRun(location: 0, length: 3)
        change(&run)
        return run
    }

    func testAPlainRunKeepsTheFont() {
        XCTAssertEqual(base.applying(run()) { _ in 99 }, base)
    }

    func testWeightMonospaceAndSizeComeFromTheRun() {
        let bold = base.applying(run { $0.weight = "bold" }) { _ in 99 }
        XCTAssertEqual(bold.weight, "bold")
        XCTAssertEqual(bold.size, 15)
        XCTAssertEqual(bold.digits, true)
        let mono = base.applying(run { $0.mono = true }) { _ in 99 }
        XCTAssertEqual(mono.monospaced, true)
        XCTAssertNil(mono.digits)
        XCTAssertEqual(base.applying(run { $0.size = 20 }) { _ in 99 }.size, 20)
    }

    func testCodeIsOnePointSmallerThanTheFontUnlessTheRunHasASize() {
        var asked: [FontSpec] = []
        let code = base.applying(run { $0.code = true; $0.mono = true; $0.weight = "bold" }) { asked.append($0); return 15 }
        XCTAssertEqual(code.size, 14)
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(asked.first?.monospaced, true, "the size is asked of the font that the run already changed")
        XCTAssertEqual(asked.first?.weight, "bold")
        var askedAgain = false
        XCTAssertEqual(base.applying(run { $0.code = true; $0.size = 12 }) { _ in askedAgain = true; return 0 }.size, 12)
        XCTAssertFalse(askedAgain)
        XCTAssertEqual(base.applying(run { $0.code = true }) { _ in 1.5 }.size, 1, "never below one point")
    }

    func testTheNameOfAFontIsAFamilyAndNotPartOfTheRule() {
        XCTAssertNil(base.applying(run { $0.fontName = "Georgia" }) { _ in 15 }.family)
        var named = base
        named.family = "Georgia"
        XCTAssertEqual(named.applying(run { $0.weight = "bold" }) { _ in 15 }.family, "Georgia")
        XCTAssertEqual(FontSpec(size: 11).merged(with: named).family, "Georgia")
        XCTAssertNotEqual(named, base)
    }
}
