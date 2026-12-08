import Foundation
import XCTest
import LoomGeometry
@testable import LoomCore
@testable import LoomUICore
@testable import LoomUIWindows

final class TextShapeTests: XCTestCase {
    private let sentence = "The quick brown fox jumps over the lazy dog"

    private func key(_ text: String, font: FontSpec = FontSpec(), lineLimit: Int = 0, strike: Bool = false, legacyStrike: Bool = false, markdown: String = "") -> TextKey {
        TextKey(text: text, font: font, lineLimit: lineLimit, align: .start, strike: strike, underline: false, markdown: markdown, legacyStrike: legacyStrike)
    }

    private func shape(_ k: TextKey, width: CGFloat, theme: LoomTheme = .light) -> TextBox {
        LoomTextShape.box(k, width: width, theme: theme, base: LoomTextBase(theme.font(k.font)), scale: 1)
    }

    func testShortTextTakesOneLineCachedAtAnyWidth() {
        let k = key("Hello world")
        let box = shape(k, width: 500)
        let base = LoomTextBase(LoomTheme.light.font(k.font))
        XCTAssertEqual(box.lines.count, 1)
        XCTAssertFalse(box.wrapped)
        XCTAssertEqual(box.width, .greatestFiniteMagnitude)
        XCTAssertEqual(box.size.height, base.lineHeight + base.spacing)
        XCTAssertEqual(box.string, "Hello world")
    }

    func testLongTextWrapsWithinTheWidth() {
        let box = shape(key(sentence), width: 80)
        XCTAssertTrue(box.wrapped)
        XCTAssertFalse(box.truncated)
        XCTAssertGreaterThan(box.lines.count, 2)
        XCTAssertLessThanOrEqual(box.size.width, 80)
        XCTAssertEqual(box.lines.map { $0.range.length }.reduce(0, +), (sentence as NSString).length)
    }

    func testLineLimitTruncates() {
        let box = shape(key(sentence, lineLimit: 2), width: 80)
        XCTAssertTrue(box.truncated)
        XCTAssertEqual(box.lines.count, 2)
    }

    func testNativeFontLineTruncatesWithoutWrapping() {
        var theme = LoomTheme.light
        theme.nativeFonts = ["headline": LoomDirectWriteFont(name: "Georgia", size: 15)!]
        var spec = FontSpec()
        spec.style = "headline"
        let wide = shape(key("Hello", font: spec, lineLimit: 1), width: 500, theme: theme)
        XCTAssertTrue(wide.usesNativeFont)
        XCTAssertFalse(wide.truncated)
        XCTAssertEqual(wide.width, .greatestFiniteMagnitude)
        let narrow = shape(key(sentence, font: spec, lineLimit: 1), width: 60, theme: theme)
        XCTAssertTrue(narrow.truncated)
        XCTAssertFalse(narrow.wrapped)
        XCTAssertEqual(narrow.width, 60)
        XCTAssertLessThanOrEqual(narrow.size.width, 60)
        XCTAssertEqual(narrow.string as String, sentence)
    }

    func testMarkdownTakesBoldAndLinksOutOfTheText() {
        let box = shape(key("**Bold** and [link](https://telegram.org)", markdown: "bold"), width: 500)
        XCTAssertEqual(box.string, "Bold and link")
        XCTAssertEqual(box.links.map(\.target), ["https://telegram.org"])
        XCTAssertEqual(box.links.first?.range, NSRange(location: 9, length: 4))
        XCTAssertEqual(box.inks, [TextInk(ref: nil, fallback: "text"), TextInk(ref: .token("link"), fallback: "accent")])
    }

    func testRichRunsGetInksFontsBackgroundsAndPadding() {
        let theme = LoomTheme.light
        var code = LoomRun(location: 0, length: 4)
        code.background = .token("accent")
        code.code = true
        var red = LoomRun(location: 5, length: 3)
        red.color = .rgba(0xff0000ff)
        var hidden = LoomRun(location: 9, length: 4)
        hidden.background = .token("missing")
        let k = key("code red text")
        let base = LoomTextBase(theme.font(k.font))
        let out = LoomTextShape.richString(LoomRichText(string: "code red text", runs: [code, red, hidden]), k, base.attributes, base.font, theme: theme, scale: 1)
        XCTAssertEqual(out.inks, [TextInk(ref: nil, fallback: "text"), TextInk(ref: .rgba(0xff0000ff), fallback: "text")])
        XCTAssertEqual(out.backgroundInks, [.token("accent")])
        XCTAssertEqual(out.backgrounds.map(\.range), [NSRange(location: 0, length: 4)])
        XCTAssertEqual(out.backgrounds.first?.pad, TextBox.codePad)
        XCTAssertTrue(out.hiddenBackground)
        let runs = out.string.runs
        XCTAssertEqual(runs.first?.text, "cod")
        XCTAssertEqual(runs.first?.style.font.pointSize, base.font.pointSize - 1)
        XCTAssertEqual(runs[1].text, "e")
        XCTAssertEqual(runs[1].style.kern, TextBox.codePad)
        XCTAssertEqual(runs.first { $0.text == "red" }?.style.inkIndex, 1)
    }

    func testLegacyStrikeMovesTheStrikeOutOfTheText() {
        let k = key("struck", strike: true, legacyStrike: true)
        let box = shape(k, width: 500)
        let cap = LoomTextFont(LoomTheme.light.font(k.font)).capHeight
        XCTAssertEqual(box.legacyStrikes, [LoomLegacyStrike(range: NSRange(location: 0, length: 6), cap: cap, ink: nil, color: nil)])
        XCTAssertFalse(box.hasStrike)
    }

    func testLegacyStrikeMergesAdjacentRunsAndKeepsTheirInk() {
        let font = LoomTheme.light.font(FontSpec())
        let builder = LoomStyledTextBuilder("abcdef", LoomTextAttributes(font: font))
        let black = LoomCGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        let red = LoomCGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        builder.setBaseInk(0, black)
        builder.strike(NSRange(location: 0, length: 1))
        builder.strike(NSRange(location: 1, length: 1))
        builder.strike(NSRange(location: 3, length: 2))
        builder.setInk(2, red, in: NSRange(location: 3, length: 2))
        var text = builder.text
        XCTAssertTrue(text.hasStrike)
        let strikes = LoomLegacyStrike.extract(&text, base: font)
        let cap = LoomTextFont(font).capHeight
        XCTAssertEqual(strikes, [LoomLegacyStrike(range: NSRange(location: 0, length: 2), cap: cap, ink: 0, color: black),
                                 LoomLegacyStrike(range: NSRange(location: 3, length: 2), cap: cap, ink: 2, color: red)])
        XCTAssertFalse(text.hasStrike)
        XCTAssertEqual(text.runs.filter { $0.style.legacyStrike != nil }.map(\.text), ["ab", "de"])
    }
}
