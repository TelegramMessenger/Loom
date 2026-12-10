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

    func testItalicAndDesignVariantsKeepTheSizeAndWeight() {
        let bold = LoomDirectWriteFont.systemFont(ofSize: 20, weight: .bold)
        let italic = bold.withItalic()
        XCTAssertTrue(italic.isItalic)
        XCTAssertEqual(italic.familyName, "Segoe UI")
        XCTAssertEqual(italic.pointSize, 20)
        XCTAssertEqual(italic.weight, .bold)
        XCTAssertNotEqual(italic, bold)
        XCTAssertNotEqual(line("abcdefghij", italic).width, line("abcdefghij", bold).width, "the layout takes the italic face")
        let mono = italic.withDesign("monospaced")
        XCTAssertEqual(mono?.familyName, "Consolas")
        XCTAssertEqual(mono?.weight, .bold)
        XCTAssertEqual(mono?.isItalic, true)
        XCTAssertEqual(mono?.pointSize, 20)
        if let mono {
            XCTAssertEqual(line("iiii", mono).width, line("MMMM", mono).width, accuracy: 0.001)
        }
        XCTAssertEqual(font.withDesign("serif")?.familyName, "Cambria")
        XCTAssertNil(font.withDesign("rounded"))
        XCTAssertNil(font.withDesign("default"))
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

    func testTheLineHeightIsTheFontsAscentAndDescentFloored() {
        let font = LoomTextFont(.systemFont(ofSize: 14))
        XCTAssertEqual(font.ascent, 14 * 2210 / 2048, accuracy: 1e-3)
        XCTAssertEqual(font.descent, 14 * 514 / 2048, accuracy: 1e-3)
        XCTAssertEqual(font.lineHeight, 18)
        XCTAssertEqual(font.spacing, 2)
        XCTAssertEqual(LoomTextFont(.systemFont(ofSize: 40)).lineHeight, 53)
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

    private let alef = "\u{05D0}", bet = "\u{05D1}", gimel = "\u{05D2}"

    private func extent(_ line: LoomTextLine, _ index: Int) throws -> LoomTextExtent {
        try XCTUnwrap(line.glyphExtent(from: index, to: index + 1))
    }

    private func assertCarets(_ line: LoomTextLine, _ index: Int, _ primary: CGFloat, _ secondary: CGFloat, file: StaticString = #filePath, line number: UInt = #line) {
        let carets = line.carets(at: index)
        XCTAssertEqual(carets.primary, primary, accuracy: 1e-3, "primary at \(index)", file: file, line: number)
        XCTAssertEqual(carets.secondary, secondary, accuracy: 1e-3, "secondary at \(index)", file: file, line: number)
        XCTAssertEqual(line.offset(at: index), carets.primary, file: file, line: number)
    }

    private func hit(_ line: LoomTextLine, _ x: CGFloat) -> Int {
        line.index(at: CGPoint(x: x, y: 0))
    }

    func testLeftToRightCaretsAreGlyphEdges() throws {
        let abc = line("abc")
        let a = try extent(abc, 0), b = try extent(abc, 1)
        assertCarets(abc, -1, 0, 0)
        assertCarets(abc, 0, 0, 0)
        assertCarets(abc, 1, a.upper, a.upper)
        assertCarets(abc, 2, b.upper, b.upper)
        assertCarets(abc, 3, abc.width, abc.width)
        assertCarets(abc, 4, abc.width, abc.width)
        XCTAssertEqual(hit(abc, -5), 0)
        XCTAssertEqual(hit(abc, a.upper / 2 - 0.5), 0)
        XCTAssertEqual(hit(abc, a.upper / 2 + 0.5), 1)
        XCTAssertEqual(hit(abc, b.lower + 0.5), 1)
        XCTAssertEqual(hit(abc, b.upper - 0.5), 2)
        XCTAssertEqual(hit(abc, abc.width + 5), 3)
    }

    func testOnlyAPointPastTheTextTakesItsLineBreak() throws {
        for lineBreak in ["\n", "\r\n"] {
            let broken = line("abc" + lineBreak)
            let c = try extent(broken, 2)
            XCTAssertEqual(hit(broken, c.lower + 0.5), 2)
            XCTAssertEqual(hit(broken, c.upper - 0.5), 3)
            XCTAssertEqual(hit(broken, c.upper + 5), 3 + lineBreak.utf16.count)
        }
    }

    func testRightToLeftCaretsStartAtTheRight() throws {
        let hebrew = line(alef + bet + gimel)
        let first = try extent(hebrew, 0), second = try extent(hebrew, 1)
        XCTAssertEqual(first.upper, hebrew.width, accuracy: 1e-3)
        assertCarets(hebrew, 0, hebrew.width, hebrew.width)
        assertCarets(hebrew, 1, first.lower, first.lower)
        assertCarets(hebrew, 2, second.lower, second.lower)
        assertCarets(hebrew, 3, 0, 0)
        XCTAssertEqual(hit(hebrew, -5), 3)
        XCTAssertEqual(hit(hebrew, hebrew.width + 5), 0)
        XCTAssertEqual(hit(hebrew, first.upper - 0.5), 0)
        XCTAssertEqual(hit(hebrew, first.lower + 0.5), 1)
        XCTAssertEqual(hit(hebrew, second.upper - 0.5), 1)
    }

    func testALeftToRightParagraphPutsThePrimaryCaretAfterThePreviousCharacter() throws {
        let mixed = line("ab" + alef + bet)
        let b = try extent(mixed, 1), first = try extent(mixed, 2), second = try extent(mixed, 3)
        XCTAssertEqual(b.upper, second.lower, accuracy: 1e-3)
        XCTAssertEqual(first.upper, mixed.width, accuracy: 1e-3)
        assertCarets(mixed, 2, b.upper, mixed.width)
        assertCarets(mixed, 3, second.upper, second.upper)
        assertCarets(mixed, 4, second.lower, mixed.width)
        XCTAssertEqual(hit(mixed, second.lower + 0.5), 4)
        XCTAssertEqual(hit(mixed, second.upper - 0.5), 3)
        XCTAssertEqual(hit(mixed, first.upper - 0.5), 2)
        XCTAssertEqual(hit(mixed, -5), 0)
        XCTAssertEqual(hit(mixed, mixed.width + 5), 4)
    }

    func testARightToLeftParagraphStartsAtTheRightAndPutsThePrimaryCaretBeforeTheNextCharacter() throws {
        let mixed = line(alef + bet + "ab")
        let first = try extent(mixed, 0), second = try extent(mixed, 1), a = try extent(mixed, 2), b = try extent(mixed, 3)
        XCTAssertEqual(a.lower, 0, accuracy: 1e-3)
        XCTAssertEqual(first.upper, mixed.width, accuracy: 1e-3)
        XCTAssertEqual(second.lower, b.upper, accuracy: 1e-3)
        assertCarets(mixed, 0, mixed.width, mixed.width)
        assertCarets(mixed, 2, 0, second.lower)
        assertCarets(mixed, 3, a.upper, a.upper)
        assertCarets(mixed, 4, 0, b.upper)
        XCTAssertEqual(hit(mixed, -5), 4)
        XCTAssertEqual(hit(mixed, mixed.width + 5), 0)
        XCTAssertEqual(hit(mixed, 0.5), 2)
        XCTAssertEqual(hit(mixed, b.upper - 0.5), 4)
        XCTAssertEqual(hit(mixed, second.lower + 0.5), 2)
    }

    func testCaretsInsideAClusterGoToItsEnd() throws {
        let accented = line("e\u{0301}x")
        let x = try extent(accented, 2)
        assertCarets(accented, 1, x.lower, x.lower)
        assertCarets(accented, 2, x.lower, x.lower)
        XCTAssertEqual(hit(accented, x.lower / 2 + 0.5), 2)
        let emoji = line("a\u{1F600}b")
        let face = try extent(emoji, 1)
        assertCarets(emoji, 2, face.upper, face.upper)
        assertCarets(emoji, 3, face.upper, face.upper)
        XCTAssertEqual(hit(emoji, face.lower + 0.5), 1)
        XCTAssertEqual(hit(emoji, face.upper - 0.5), 3)
    }

    private var ellipsis: LoomTextLine { line("\u{2026}") }

    private func span(_ line: LoomTextLine, _ from: Int, _ to: Int) -> CGFloat {
        guard to > from, let extent = line.glyphExtent(from: from, to: to) else { return 0 }
        return extent.upper - extent.lower
    }

    private func assertTruncated(_ result: LoomTextLine?, glyphs: Int, width: CGFloat, file: StaticString = #filePath, line number: UInt = #line) {
        guard let result else { return XCTFail("nil", file: file, line: number) }
        XCTAssertEqual(result.glyphCount, glyphs, file: file, line: number)
        XCTAssertEqual(result.width, width, accuracy: 0.5, file: file, line: number)
    }

    func testALineThatFitsIsKeptAndATokenThatDoesNotFitGivesNothing() {
        let full = line("abcdefghij"), token = ellipsis
        XCTAssertEqual(full.truncated(to: full.width, .end, token: token)?.glyphCount, 10)
        XCTAssertEqual(full.truncated(to: full.width + 50, .middle, token: token)?.glyphCount, 10)
        XCTAssertNil(full.truncated(to: token.width - 0.5, .end, token: token))
        XCTAssertNil(full.truncated(to: 0, .start, token: token))
        assertTruncated(full.truncated(to: token.width, .end, token: token), glyphs: 1, width: token.width)
        let spaced = line("abc   ")
        assertTruncated(spaced.truncated(to: spaced.trimmedWidth + 1, .end, token: token), glyphs: 3, width: spaced.trimmedWidth)
        XCTAssertEqual(full.truncated(to: token.width - 0.5, token: LoomTextStyle(font: font)).glyphCount, 1)
    }

    func testTheEndKeepsTheLongestPrefixThatFitsBesideTheToken() {
        let full = line("abcdefghij"), token = ellipsis
        let six = span(full, 0, 6), seven = span(full, 0, 7)
        assertTruncated(full.truncated(to: six + token.width + 0.01, .end, token: token), glyphs: 7, width: six + token.width)
        assertTruncated(full.truncated(to: seven + token.width - 0.01, .end, token: token), glyphs: 7, width: six + token.width)
        assertTruncated(full.truncated(to: seven + token.width + 0.01, .end, token: token), glyphs: 8, width: seven + token.width)
    }

    func testTheStartKeepsTheLongestSuffixThatFits() {
        let full = line("abcdefghij"), token = ellipsis
        let three = span(full, 7, 10), four = span(full, 6, 10)
        assertTruncated(full.truncated(to: three + token.width + 0.01, .start, token: token), glyphs: 4, width: three + token.width)
        assertTruncated(full.truncated(to: four + token.width - 0.01, .start, token: token), glyphs: 4, width: three + token.width)
    }

    func testTheMiddleGivesEachSideHalfOfWhatTheTokenLeaves() {
        let full = line("abcdefghij"), token = ellipsis
        let half = span(full, 0, 3) + 0.01
        let budget = 2 * half
        var tail = 10
        while tail > 0, span(full, tail - 1, 10) <= half { tail -= 1 }
        let kept = 3 + (10 - tail)
        assertTruncated(full.truncated(to: budget + token.width, .middle, token: token), glyphs: kept + 1, width: span(full, 0, 3) + span(full, tail, 10) + token.width)
    }

    func testWhitespaceBesideTheTokenIsDropped() {
        let spaced = line("abc   defgh"), token = ellipsis
        let fourWithSpace = span(spaced, 0, 4)
        assertTruncated(spaced.truncated(to: fourWithSpace + token.width + 0.01, .end, token: token), glyphs: 4, width: span(spaced, 0, 3) + token.width)
        let suffix = span(spaced, 5, 11)
        assertTruncated(spaced.truncated(to: suffix + token.width + 0.01, .start, token: token), glyphs: 6, width: span(spaced, 6, 11) + token.width)
    }

    func testTruncationKeepsWholeClusters() {
        let emoji = line("a\u{1F600}\u{1F600}b"), token = ellipsis
        let a = span(emoji, 0, 1), face = span(emoji, 1, 3)
        assertTruncated(emoji.truncated(to: a + face + token.width - 0.5, .end, token: token), glyphs: 2, width: a + token.width)
        assertTruncated(emoji.truncated(to: a + face + token.width + 0.01, .end, token: token), glyphs: 3, width: a + face + token.width)
    }

    func testARightToLeftLineKeepsItsLogicalPrefixWithTheTokenAtTheLeft() throws {
        let hebrew = line(alef + bet + gimel + "\u{05D3}\u{05D4}\u{05D5}"), token = ellipsis
        let three = span(hebrew, 0, 3)
        let cut = try XCTUnwrap(hebrew.truncated(to: three + token.width + 0.01, .end, token: token))
        XCTAssertEqual(cut.glyphCount, 4)
        let first = try XCTUnwrap(cut.glyphExtent(from: 0, to: 1))
        XCTAssertEqual(first.upper, cut.width, accuracy: 1e-3)
        let tokenExtent = try XCTUnwrap(cut.glyphExtent(from: 3, to: 4))
        XCTAssertEqual(tokenExtent.lower, 0, accuracy: 1e-3)
    }

    func testThePenOffsetPlacesTheTrimmedLine() {
        let spaced = line("abc   ")
        XCTAssertEqual(spaced.penOffset(flush: 0, width: 200), 0)
        XCTAssertEqual(spaced.penOffset(flush: 0.5, width: 200), (200 - spaced.trimmedWidth) / 2, accuracy: 1e-9)
        XCTAssertEqual(spaced.penOffset(flush: 1, width: 200), 200 - spaced.trimmedWidth, accuracy: 1e-9)
        XCTAssertEqual(spaced.penOffset(flush: 2, width: 200), 200 - spaced.trimmedWidth, accuracy: 1e-9)
        XCTAssertEqual(spaced.penOffset(flush: -1, width: 200), 0)
        XCTAssertEqual(spaced.penOffset(flush: 1, width: 10), 10 - spaced.trimmedWidth, accuracy: 1e-9)
    }

    func testTheFirstRunIsTheLeftmost() {
        XCTAssertFalse(line("ab" + alef + bet).firstRunIsRightToLeft)
        XCTAssertFalse(line(alef + bet + "ab").firstRunIsRightToLeft)
        XCTAssertTrue(line(alef + bet).firstRunIsRightToLeft)
        XCTAssertTrue(line("a " + alef + bet).containsRightToLeft)
        XCTAssertFalse(line("").firstRunIsRightToLeft)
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
