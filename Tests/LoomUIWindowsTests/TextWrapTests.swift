import Foundation
import XCTest
import LoomGeometry
@testable import LoomUICore
@testable import LoomUIWindows

final class TextWrapTests: XCTestCase {
    private var courier: LoomDirectWriteFont { LoomDirectWriteFont(name: "Courier New", size: 10)! }

    private func shaper(_ text: String) -> LoomTextShaper {
        LoomTextShaper(runs: [LoomTextRun(text: text, style: LoomTextStyle(font: courier))])
    }

    private var baselines: LoomTextBaselines {
        LoomTextBaselines(cssLineHeight: nil, lineHeight: 12, spacing: 1, font: courier)
    }

    private func token() -> LoomTextLine {
        shaper("\u{2026}").line(from: 0, count: 1)
    }

    func testLinesBreakAtWordsAndStackOnTheirBaselines() {
        let text = "hello world foo"
        let shaper = shaper(text)
        let width = shaper.line(from: 0, count: 11).width + 1
        var calls = 0
        let out = LoomTextWrap.wrap(shaper, length: 15, width: width, limit: .max, firstLineIndent: 0, balance: false,
                                    truncation: .end, baselines: baselines) { _, _ in calls += 1; return token() }
        XCTAssertEqual(out.lines.map { $0.range.location }, [0, 12])
        XCTAssertEqual(out.origins.map { $0.y }, [baselines.baseline(0), baselines.baseline(1)])
        XCTAssertEqual(out.height, 2 * 13)
        XCTAssertFalse(out.truncated)
        XCTAssertEqual(calls, 0)
        XCTAssertLessThanOrEqual(out.width, width)
    }

    func testTheLastAllowedLineIsTruncatedWithTheToken() {
        let shaper = shaper("hello world foo")
        let width = shaper.line(from: 0, count: 11).width + 1
        var asked: [(Int, CGFloat)] = []
        let out = LoomTextWrap.wrap(shaper, length: 15, width: width, limit: 1, firstLineIndent: 4, balance: false,
                                    truncation: .end, baselines: baselines) { start, lineWidth in asked.append((start, lineWidth)); return token() }
        XCTAssertEqual(out.lines.count, 1)
        XCTAssertTrue(out.truncated)
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(asked.first?.0, 0)
        XCTAssertEqual(asked.first?.1 ?? 0, width - 4, accuracy: 1e-9)
        XCTAssertEqual(out.origins.first?.x, 4)
        XCTAssertLessThanOrEqual(out.lines[0].trimmedWidth, width - 4)
    }

    func testBalancingKeepsTheLineCountAtTheNarrowestWidth() {
        let text = "aaaa bbbb cccc dddd eeee"
        let shaper = shaper(text)
        let width = shaper.line(from: 0, count: 20).width + 1
        let balanced = LoomTextWrap.balancedWidth(shaper, length: 24, width: width)
        XCTAssertLessThan(balanced, width)
        let wide = LoomTextWrap.wrap(shaper, length: 24, width: width, limit: .max, firstLineIndent: 0, balance: false, truncation: .end, baselines: baselines) { _, _ in token() }
        let even = LoomTextWrap.wrap(shaper, length: 24, width: width, limit: .max, firstLineIndent: 0, balance: true, truncation: .end, baselines: baselines) { _, _ in token() }
        XCTAssertEqual(wide.lines.count, 2)
        XCTAssertEqual(even.lines.count, 2)
        XCTAssertEqual(wide.lines.map { $0.range.location }, [0, 20])
        XCTAssertEqual(even.lines.map { $0.range.location }, [0, 15])
        XCTAssertEqual(LoomTextWrap.wrap(shaper, length: 24, width: balanced - 1, limit: .max, firstLineIndent: 0, balance: false, truncation: .end, baselines: baselines) { _, _ in token() }.lines.count, 3)
    }

    func testCssLineHeightSpacesBaselinesEvenlyOnHalfPoints() {
        let css = LoomTextBaselines(cssLineHeight: 21, lineHeight: 12, spacing: 1, font: courier)
        XCTAssertEqual(css.lineHeight, 21)
        XCTAssertEqual(css.spacing, 0)
        for k in 0..<4 {
            XCTAssertEqual(css.baseline(k + 1) - css.baseline(k), 21, accuracy: 0.5)
            XCTAssertEqual((css.baseline(k) * 2).rounded(), css.baseline(k) * 2)
        }
        XCTAssertEqual(baselines.baseline(0), 10)
        XCTAssertEqual(baselines.baseline(1), 23)
    }

    func testAlignmentMovesEachLineIntoTheFreeSpace() {
        let shaper = shaper("ab abcd")
        let lines = [shaper.line(from: 0, count: 3), shaper.line(from: 3, count: 4)]
        var centered = [CGPoint(x: 0, y: 10), CGPoint(x: 0, y: 23)]
        LoomTextWrap.align(lines, origins: &centered, width: 100, center: true, rightToLeftOnly: false)
        XCTAssertEqual(centered[0].x, (100 - lines[0].trimmedWidth) / 2, accuracy: 1e-9)
        XCTAssertEqual(centered[1].x, (100 - lines[1].trimmedWidth) / 2, accuracy: 1e-9)
        var ended = [CGPoint(x: 0, y: 10), CGPoint(x: 0, y: 23)]
        LoomTextWrap.align(lines, origins: &ended, width: 100, center: false, rightToLeftOnly: false)
        XCTAssertEqual(ended[1].x, 100 - lines[1].trimmedWidth, accuracy: 1e-9)
        var natural = [CGPoint(x: 0, y: 10), CGPoint(x: 0, y: 23)]
        LoomTextWrap.align(lines, origins: &natural, width: 100, center: false, rightToLeftOnly: true)
        XCTAssertEqual(natural.map { $0.x }, [0, 0])
    }
}
