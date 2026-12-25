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

    func testMonospacedTextInsideANamedFontIsMonospaced() {
        var named = base
        named.family = "Georgia"
        let code = named.applying(run { $0.code = true; $0.mono = true }) { _ in 15 }
        XCTAssertNil(code.family)
        XCTAssertEqual(code.monospaced, true)
        XCTAssertNil(FontSpec(size: 11, monospaced: true).merged(with: named).family)
    }

    func testAFontWithAFamilyIsNotBiggerThanOneWithout() {
        XCTAssertEqual(MemoryLayout<FontSpec>.size, 53)
        var named = base
        named.family = "Georgia"
        XCTAssertEqual(named.family, "Georgia")
        named.family = nil
        XCTAssertNil(named.family)
        XCTAssertEqual(named, base)
    }

    func testTheSameNameIsTheSameFontAndADifferentNameIsAnother() {
        var a = base, b = base, c = base
        a.family = "Fira Sans"
        b.family = "Fira Sans"
        c.family = "Fira Code"
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.hashValue, b.hashValue)
        XCTAssertNotEqual(a, c)
        XCTAssertEqual(c.family, "Fira Code")
        XCTAssertEqual(c.merged(with: a).family, "Fira Code", "the font's own family wins over the parent's")
        XCTAssertEqual(FontSpec(size: 9).merged(with: a).family, "Fira Sans")
    }

    func testAFullTableKeepsWhatItHasAndGivesTheRestNoFamily() {
        let table = LoomFontFamilies.Table(limit: 3)
        let first = (0..<5).map { table.index(of: "family \($0)") }
        XCTAssertEqual(first, [1, 2, 3, 0, 0])
        XCTAssertEqual(table.index(of: "family 1"), 2, "a known name is still found when the table is full")
        XCTAssertEqual(table.name(of: 3), "family 2")
        XCTAssertNil(table.name(of: 0))
        XCTAssertNil(table.name(of: 200))
        XCTAssertEqual(table.index(of: ""), 0)
    }

    func testManyThreadsAskingForTheSameNamesAgreeOnTheIndices() {
        let table = LoomFontFamilies.Table(limit: 255)
        let names = (0..<40).map { "thread family \($0)" }
        let lock = NSLock()
        var results: [[UInt8]] = []
        DispatchQueue.concurrentPerform(iterations: 8) { turn in
            let ordered = turn % 2 == 0 ? names : names.reversed()
            let got = Dictionary(uniqueKeysWithValues: zip(ordered, ordered.map { table.index(of: $0) }))
            lock.lock()
            results.append(names.map { got[$0]! })
            lock.unlock()
        }
        XCTAssertEqual(Set(results).count, 1)
        XCTAssertEqual(Set(results[0]).count, 40)
        XCTAssertEqual(results[0].map { table.name(of: $0) }, names)
    }
}
