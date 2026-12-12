import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class SharedTextBoxTests: XCTestCase {
    private let source = """
    VStack(spacing: 0) {
        Text("A shared title that wraps across the width of the card").frame(width: 120)
        Text("Second line of text")
    }
    """

    private func view(_ theme: LoomTheme = .light) throws -> LoomView {
        LoomView(document: try Document(data: LoomCompiler.compile(source).encoded()), theme: theme, frame: NSRect(x: 0, y: 0, width: 300, height: 200))
    }

    private func boxes(_ view: LoomView) -> [TextBox] {
        var found: [TextBox] = []
        view.runtime.root.forEachDescendant { if let b = $0.textLayout as? TextBox { found.append(b) } }
        return found
    }

    override func setUp() {
        super.setUp()
        LoomSharedTextBoxes.shared.removeAll()
    }

    func testWrappedAndTruncatedTextMatchesColdLayoutAfterMeasuringNaturalWidth() throws {
        let warmed = TextSystem(theme: .light)
        warmed.sharedBoxes = LoomSharedTextBoxes(limit: 64)
        let cold = TextSystem(theme: .light)
        cold.sharedBoxes = nil
        for string in ["The quick brown fox jumps over the lazy dog 123", "مرحبا بالعالم 123 — café 👩🏽‍💻", "Short   ", "First line\nSecond line"] {
            for (limit, truncation, indent) in [(0, 0, 0), (1, 0, 0), (1, 1, 0), (2, 2, 0), (2, 0, 20)] {
                var key = TextKey(text: string, font: FontSpec(size: 13, weight: nil), lineLimit: limit, align: .start, strike: false, underline: false)
                key.truncation = UInt8(truncation)
                key.firstLineIndent = CGFloat(indent)
                let natural = warmed.box(for: key)
                for width: CGFloat in [4, 44, 85.5, 145, natural.size.width - 1, natural.size.width - 0.25, natural.size.width] {
                    let actual = try XCTUnwrap(warmed.layout(key, width: width, generation: nil))
                    let expected = try XCTUnwrap(cold.layout(key, width: width, generation: nil))
                    XCTAssertEqual(actual.size, expected.size)
                    XCTAssertEqual(actual.origins, expected.origins)
                    XCTAssertEqual(actual.truncated, expected.truncated)
                    XCTAssertEqual(actual.wrapped, expected.wrapped)
                    XCTAssertEqual(actual.lines.count, expected.lines.count)
                    XCTAssertEqual(actual.truncationSource != nil, expected.truncationSource != nil)
                    for (a, b) in zip(actual.lines, expected.lines) {
                        XCTAssertEqual(CTLineGetStringRange(a).location, CTLineGetStringRange(b).location)
                        XCTAssertEqual(CTLineGetStringRange(a).length, CTLineGetStringRange(b).length)
                        XCTAssertEqual(CTLineGetTypographicBounds(a, nil, nil, nil), CTLineGetTypographicBounds(b, nil, nil, nil))
                    }
                }
            }
        }
    }

    func testTruncationTokenFollowsFontAndDecorationAcrossRepeatedLayouts() throws {
        var theme = LoomTheme.light
        theme.nativeFonts["nativeCaption"] = NSFont.systemFont(ofSize: 17)
        let system = TextSystem(theme: theme)
        system.sharedBoxes = nil
        let regular = FontSpec(size: 13)
        let bold = FontSpec(size: 21, weight: "bold")
        let native = FontSpec(style: "nativeCaption")
        for (font, limit, strike, underline) in [(regular, 2, false, false), (regular, 1, false, true), (bold, 1, false, false), (bold, 2, true, false), (native, 1, false, false), (regular, 1, false, false)] {
            for truncation: UInt8 in [0, 1, 2] {
                let key = TextKey(text: "This preview must be truncated even across two lines of type", font: font, lineLimit: limit, align: .start, strike: strike, underline: underline, truncation: truncation)
                let box = try XCTUnwrap(system.layout(key, width: 122, generation: nil))
                XCTAssertTrue(box.truncated)
                let line = try XCTUnwrap(box.lines.last)
                let runs = try XCTUnwrap(CTLineGetGlyphRuns(line) as? [CTRun])
                let token = try XCTUnwrap(runs.first {
                    (CTRunGetAttributes($0) as NSDictionary)[TextBox.truncationTokenKey.rawValue] != nil
                })
                let attrs = CTRunGetAttributes(token) as NSDictionary
                let tokenFont = try XCTUnwrap(attrs[kCTFontAttributeName as String] as? NSFont)
                XCTAssertEqual(tokenFont.fontName, theme.font(font).fontName)
                XCTAssertEqual(tokenFont.pointSize, theme.font(font).pointSize)
                XCTAssertEqual(attrs[TextBox.underlineKey.rawValue] != nil, underline)
                XCTAssertEqual(attrs[NSAttributedString.Key.strikethroughStyle.rawValue] != nil, strike)
                XCTAssertEqual(attrs[kCTForegroundColorFromContextAttributeName as String] as? Bool, true)
            }
        }
    }

    func testASecondViewReusesTheShapedBoxesWithoutShaping() throws {
        let first = try view()
        let second = try view()
        XCTAssertEqual(boxes(first).count, 2)
        XCTAssertEqual(second.textSystem.layouts, 0, "the second view shapes nothing")
        for (a, b) in zip(boxes(first), boxes(second)) { XCTAssertTrue(a === b) }
        XCTAssertEqual(boxes(first).map(\.size), boxes(second).map(\.size))
    }

    func testAnotherPaletteShapesItsOwnBoxes() throws {
        let light = try view(.light)
        let dark = try view(.dark)
        XCTAssertGreaterThan(dark.textSystem.layouts, 0)
        for (a, b) in zip(boxes(light), boxes(dark)) { XCTAssertFalse(a === b) }
    }

    func testThePaletteKeyFollowsColoursFontsAndAppearance() {
        let light = LoomSharedTextBoxes.palette(.light)
        XCTAssertEqual(LoomSharedTextBoxes.palette(.light), light)
        XCTAssertNotEqual(LoomSharedTextBoxes.palette(.dark), light)
        var recoloured = LoomTheme.light
        recoloured.colors["text"] = LoomTheme.rgb(0x123456)
        XCTAssertNotEqual(LoomSharedTextBoxes.palette(recoloured), light)
        var resized = LoomTheme.light
        resized.fontSizes["body"] = (21, "regular")
        XCTAssertNotEqual(LoomSharedTextBoxes.palette(resized), light)
        XCTAssertEqual(LoomSharedTextBoxes.palette(.light), light)
    }

    func testThePoolIsBoundedAndPurged() throws {
        let pool = LoomSharedTextBoxes(limit: 3)
        let box = TextBox(key: TextKey(text: "x", font: FontSpec(), lineLimit: 0, align: .start, strike: false, underline: false), width: 10, lines: [], origins: [], size: .zero)
        for i in 0..<5 {
            pool.set(LoomSharedTextBoxes.Key(palette: 1, text: TextKey(text: "\(i)", font: FontSpec(), lineLimit: 0, align: .start, strike: false, underline: false), width: 10), box)
        }
        XCTAssertEqual(pool.count, 3)
        _ = try view()
        XCTAssertGreaterThan(LoomSharedTextBoxes.shared.count, 0)
        LoomCaches.purge()
        XCTAssertEqual(LoomSharedTextBoxes.shared.count, 0)
    }

    func testThePoolDoesNotKeepReleasedBoxes() {
        let pool = LoomSharedTextBoxes(limit: 8)
        let key = LoomSharedTextBoxes.Key(palette: 1, text: TextKey(text: "gone", font: FontSpec(), lineLimit: 0, align: .start, strike: false, underline: false), width: 10)
        var box: TextBox? = TextBox(key: key.text, width: 10, lines: [], origins: [], size: .zero)
        pool.set(key, box!)
        XCTAssertTrue(pool.get(key) === box)
        box = nil
        XCTAssertNil(pool.get(key))
    }
}
