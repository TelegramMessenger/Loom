#if !canImport(CoreText)
import Foundation
@testable import LoomCore
@testable import LoomUI
import XCTest

final class SpanShaperTests: XCTestCase {
    private let font = LoomFont(name: "Fixed", size: 13, ascender: 12, descender: -3, capHeight: 9)

    func testPlainTextKeepsItsStringAndBaseFont() throws {
        let rich = LoomRichText(string: "hello world", runs: [])
        let shaped = try XCTUnwrap(LoomSpanShaper.attributed(rich, font: FontSpec(size: 13), color: nil, theme: .light, resolvesInk: true, nativeFont: font, nativeInk: .black))
        XCTAssertEqual(shaped.text.string, "hello world")
        XCTAssertTrue(shaped.links.isEmpty)
        XCTAssertTrue(shaped.emojis.isEmpty)
        let attributes = shaped.text.attributes(at: 0, effectiveRange: nil)
        XCTAssertEqual(attributes[.font] as? LoomFont, font)
        XCTAssertEqual(attributes[.foregroundColor] as? LoomColor, .black)
    }

    func testLinksAndEmojiAreCollectedWithTheirRanges() throws {
        var link = LoomRun(location: 0, length: 4), emoji = LoomRun(location: 5, length: 1)
        link.link = "telegram.org"
        emoji.emoji = "7"
        let rich = LoomRichText(string: "link \u{FFFC} end", runs: [link, emoji])
        let shaped = try XCTUnwrap(LoomSpanShaper.attributed(rich, font: FontSpec(size: 13), color: nil, theme: .light, resolvesInk: true, nativeFont: font, nativeInk: .black))
        XCTAssertEqual(shaped.links.map(\.target), ["telegram.org"])
        XCTAssertEqual(shaped.links.map(\.range), [NSRange(location: 0, length: 4)])
        XCTAssertEqual(shaped.emojis.map(\.id), ["7"])
        XCTAssertEqual(shaped.emojis.map(\.range), [NSRange(location: 5, length: 1)])
        XCTAssertEqual(shaped.text.attribute(.foregroundColor, at: 5, effectiveRange: nil) as? LoomColor, .clear)
    }

    func testUnsupportedRunsAreRejectedWithoutNativeFaces() {
        var spoiler = LoomRun(location: 0, length: 3)
        spoiler.spoiler = true
        let rich = LoomRichText(string: "secret", runs: [spoiler])
        XCTAssertNil(LoomSpanShaper.attributed(rich, font: FontSpec(size: 13), color: nil, theme: .light, resolvesInk: true, nativeFont: font))
        let faces = LoomCoreTextBackend.NativeFaces(bold: font, italic: font, boldItalic: font, mono: font)
        XCTAssertNotNil(LoomSpanShaper.attributed(rich, font: FontSpec(size: 13), color: nil, theme: .light, resolvesInk: true, nativeFont: font, nativeFaces: faces))
    }

    func testStrikeIsWrittenOnlyWithoutNativeFaces() throws {
        var struck = LoomRun(location: 0, length: 3)
        struck.strike = true
        let rich = LoomRichText(string: "old text", runs: [struck])
        let plain = try XCTUnwrap(LoomSpanShaper.attributed(rich, font: FontSpec(size: 13), color: nil, theme: .light, resolvesInk: false, nativeFont: font))
        XCTAssertEqual(plain.text.attribute(.strikethroughStyle, at: 0, effectiveRange: nil) as? Int, LoomTextInk.singleLine)
        let faces = LoomCoreTextBackend.NativeFaces(bold: font, italic: font, boldItalic: font, mono: font)
        let native = try XCTUnwrap(LoomSpanShaper.attributed(rich, font: FontSpec(size: 13), color: nil, theme: .light, resolvesInk: false, nativeFont: font, nativeFaces: faces))
        XCTAssertNil(native.text.attribute(.strikethroughStyle, at: 0, effectiveRange: nil))
    }
}
#endif
