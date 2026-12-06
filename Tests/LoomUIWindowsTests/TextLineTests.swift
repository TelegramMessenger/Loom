import Foundation
import XCTest
import LoomGeometry
@testable import LoomUICore
@testable import LoomUIWindows

final class TextLineTests: XCTestCase {
    private var font: LoomDirectWriteFont { .systemFont(ofSize: 20) }

    private func line(_ text: String, _ font: LoomDirectWriteFont? = nil, ink: LoomTextInk = .none) -> LoomTextLine {
        LoomTextLine(text, style: LoomTextStyle(font: font ?? self.font, ink: ink))
    }

    func testFontsResolveFamiliesAndWeights() {
        XCTAssertEqual(font.familyName, "Segoe UI")
        XCTAssertEqual(font.pointSize, 20)
        XCTAssertNil(LoomDirectWriteFont(name: "No Such Family Anywhere", size: 12))
        XCTAssertEqual(LoomDirectWriteFont(name: "Consolas", size: 12)?.familyName, "Consolas")
        XCTAssertEqual(LoomDirectWriteFont.monospacedSystemFont(ofSize: 12, weight: .regular).familyName, "Consolas")
        let weights: [(LoomDirectWriteFont.Weight, Int32)] = [(.ultraLight, 100), (.thin, 200), (.light, 300), (.regular, 400), (.medium, 500), (.semibold, 600), (.bold, 700), (.heavy, 800), (.black, 900), (.init(0.1), 400), (.init(0.15), 500)]
        for (weight, expected) in weights {
            XCTAssertEqual(weight.directWrite, expected, "\(weight.rawValue)")
        }
        XCTAssertEqual(LoomDirectWriteFont.boldSystemFont(ofSize: 20).weight, .bold)
        XCTAssertEqual(font, LoomDirectWriteFont.systemFont(ofSize: 20))
        XCTAssertEqual(Set([font, LoomDirectWriteFont.systemFont(ofSize: 20), LoomDirectWriteFont.systemFont(ofSize: 21)]).count, 2)
        XCTAssertNotEqual(LoomDirectWriteFont.monospacedDigitSystemFont(ofSize: 20, weight: .regular), font)
    }

    func testFontMetricsScaleWithTheSize() {
        let big = LoomDirectWriteFont.systemFont(ofSize: 40)
        XCTAssertGreaterThan(font.ascent, font.capHeight)
        XCTAssertGreaterThan(font.capHeight, font.xHeight)
        XCTAssertGreaterThan(font.xHeight, 0)
        XCTAssertGreaterThan(font.descent, 0)
        XCTAssertEqual(big.ascent, 2 * font.ascent, accuracy: 1e-3)
        XCTAssertEqual(big.descent, 2 * font.descent, accuracy: 1e-3)
        XCTAssertEqual(big.capHeight, 2 * font.capHeight, accuracy: 1e-3)
    }

    func testWidthsAddUpAndTrailingWhitespaceIsCountedApart() {
        let one = line("l"), two = line("ll"), space = line(" ")
        XCTAssertGreaterThan(one.width, 0)
        XCTAssertEqual(two.width, 2 * one.width, accuracy: 1e-3)
        let trailing = line("l  ")
        XCTAssertEqual(trailing.width, one.width + 2 * space.width, accuracy: 1e-3)
        XCTAssertEqual(trailing.trailingWhitespaceWidth, 2 * space.width, accuracy: 1e-3)
        XCTAssertEqual(trailing.trimmedWidth, one.width, accuracy: 1e-3)
        XCTAssertEqual(trailing.range, NSRange(location: 0, length: 3))
        XCTAssertEqual(trailing.glyphCount, 3)
        XCTAssertEqual(line("").width, 0)
        XCTAssertEqual(line("").glyphCount, 0)
    }

    func testLineMetricsAreTheLargestOfItsFonts() {
        let big = LoomDirectWriteFont.systemFont(ofSize: 40)
        let small = line("l").metrics
        XCTAssertEqual(small.ascent, font.ascent, accuracy: 1e-3)
        XCTAssertEqual(small.descent, font.descent, accuracy: 1e-3)
        XCTAssertEqual(small.leading, font.leading, accuracy: 1e-3)
        let mixed = LoomTextLine(runs: [LoomTextRun(text: "l", style: LoomTextStyle(font: font)), LoomTextRun(text: "l", style: LoomTextStyle(font: big))])
        XCTAssertEqual(mixed.metrics.ascent, big.ascent, accuracy: 1e-3)
        XCTAssertEqual(mixed.width, line("l").width + line("l", big).width, accuracy: 1e-3)
        XCTAssertEqual(mixed.metrics.width, mixed.width)
    }

    func testDirectionComesFromTheRuns() {
        XCTAssertTrue(line("abc").isLeftToRight)
        XCTAssertFalse(line("abc").containsRightToLeft)
        let hebrew = line("\u{05E9}\u{05DC}\u{05D5}\u{05DD}")
        XCTAssertTrue(hebrew.containsRightToLeft)
        XCTAssertFalse(hebrew.isLeftToRight)
        XCTAssertTrue(line("ab \u{05E9}\u{05DC}").containsRightToLeft)
    }

    func testGlyphExtentsCoverTheirCharacters() throws {
        let two = line("ll"), one = line("l").width
        let first = try XCTUnwrap(two.glyphExtent(from: 0, to: 1))
        let second = try XCTUnwrap(two.glyphExtent(from: 1, to: 2))
        XCTAssertEqual(first.lower, 0, accuracy: 1e-3)
        XCTAssertEqual(first.upper, one, accuracy: 1e-3)
        XCTAssertEqual(second.lower, one, accuracy: 1e-3)
        XCTAssertEqual(second.upper, 2 * one, accuracy: 1e-3)
        XCTAssertNil(two.glyphExtent(from: 2, to: 5))
        let hebrew = line("\u{05E9}\u{05DC}")
        let right = try XCTUnwrap(hebrew.glyphExtent(from: 0, to: 1))
        let left = try XCTUnwrap(hebrew.glyphExtent(from: 1, to: 2))
        XCTAssertGreaterThan(right.lower, left.lower)
        XCTAssertEqual(right.upper, hebrew.width, accuracy: 1e-3)
    }

    func testDrawingAdvancesThePositionAndRecordsARunEach() {
        let ctx = LoomGraphicsContext(width: 100, height: 50)
        ctx.textPosition = CGPoint(x: 5, y: 30)
        let red = LoomCoreColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        let runs = LoomTextLine(runs: [LoomTextRun(text: "a", style: LoomTextStyle(font: font, ink: .color(red))), LoomTextRun(text: "", style: LoomTextStyle(font: font, ink: .color(LoomCoreColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)))), LoomTextRun(text: "b", style: LoomTextStyle(font: font, ink: .context)), LoomTextRun(text: "c", style: LoomTextStyle(font: font))])
        ctx.setFillColor(LoomCoreColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
        ctx.addRect(CGRect(x: 0, y: 0, width: 1, height: 1))
        runs.draw(in: ctx)
        XCTAssertEqual(ctx.textPosition.x, 5 + runs.width, accuracy: 1e-9)
        XCTAssertEqual(ctx.textPosition.y, 30)
        XCTAssertFalse(ctx.isPathEmpty)
        let colors: [(CGFloat, CGFloat, CGFloat)] = ctx.drawing().commands.compactMap {
            guard case let .glyphs(glyphs) = $0, let c = glyphs.paint.color.components else { return nil }
            return (c[0], c[1], c[2])
        }
        XCTAssertEqual(colors.count, 3)
        XCTAssertTrue(colors.count == 3 && colors[0] == (1, 0, 0) && colors[1] == (0, 1, 0) && colors[2] == (0, 0, 0), "\(colors)")
    }
}
