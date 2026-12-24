#if !canImport(CoreText)
import Foundation
@testable import LoomCore
@testable import LoomUI
import XCTest

final class PortableParagraphTests: XCTestCase {
    private final class FixedShaper: LoomTextShaper {
        func clusters(of text: String, style: LoomClusterStyle) -> [LoomGlyphCluster] {
            (0 ..< text.utf16.count).map { LoomGlyphCluster(range: NSRange(location: $0, length: 1), advance: 10, rightToLeft: false) }
        }
    }

    private let font = LoomFont(name: "Fixed", size: 13, ascender: 12, descender: -3, capHeight: 9)

    override func setUp() {
        super.setUp()
        let previous = LoomTextShapers.current
        LoomTextShapers.current = FixedShaper()
        addTeardownBlock { LoomTextShapers.current = previous }
    }

    func testALabelWrapsAndItsEmbeddedGlyphsAreHidden() {
        let label = LoomCoreTextBackend.Label("aaaa bbbb cccc", font: font, color: .black)
        let hidden = NSRange(location: 5, length: 4)
        let paragraph = TextSystem.AttributedParagraph(label, embeddedRanges: [hidden])
        XCTAssertEqual(paragraph.label.foreground(at: 5), LoomColor.clear)
        XCTAssertEqual(paragraph.label.foreground(at: 0), LoomColor.black)
        let shape = paragraph.shape(width: 95)
        XCTAssertEqual(shape.lines.count, 2)
        XCTAssertEqual(shape.embeddedItems.map(\.range), [hidden])
        XCTAssertEqual(shape.embeddedItems.first?.rect.width, 44)
        XCTAssertEqual(paragraph.shape(width: 1000).lines.count, 1)
    }

    func testDecorationsAreSeenAndTheStrikeIsTakenOut() {
        var struck = LoomCoreTextBackend.Label.Span("old", font: font, color: .black)
        struck.strikethrough = true
        let label = LoomCoreTextBackend.Label(spans: [struck, .init(" new", font: font, underline: true)])
        XCTAssertTrue(label.decorationFlags.strikethrough && label.decorationFlags.underline)
        XCTAssertFalse(label.removingStrikethrough().decorationFlags.strikethrough)
        XCTAssertTrue(label.removingStrikethrough().decorationFlags.underline)
    }

    func testAQuoteKeepsItsBlockItsInkAndItsEmoji() throws {
        let string = "before\nquoted\nx"
        var quoted = LoomRun(location: 7, length: 6), emoji = LoomRun(location: 14, length: 1)
        quoted.quote = LoomQuote(id: "q", color: .token("accent"))
        emoji.emoji = "7"
        let spans = LoomParsedSpans(LoomRichText(string: string, runs: [quoted, emoji]))
        let faces = LoomCoreTextBackend.NativeFaces(bold: font, italic: font, boldItalic: font, mono: font, inks: ["accent": .white])
        let paragraph = try XCTUnwrap(LoomCoreTextBackend.quotedParagraph(spans, font: font, ink: .black, faces: faces, headerFont: font))
        XCTAssertEqual(paragraph.quotes.map(\.main), [LoomColor.white])
        XCTAssertEqual(paragraph.emojis.map(\.id), ["7"])
        XCTAssertEqual(paragraph.label.foreground(at: 0), LoomColor.black)
        let shape = paragraph.paragraph.shape(width: 300)
        XCTAssertEqual(shape.blocks.count, 1)
        XCTAssertEqual(shape.lines.count, 3)
    }
}
#endif
