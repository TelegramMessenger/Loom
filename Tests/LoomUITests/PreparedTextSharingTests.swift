import AppKit
import CoreText
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class PreparedTextSharingTests: XCTestCase {
    private func renderPixels(_ box: TextBox, width: CGFloat = 240, height: CGFloat = 64) throws -> Data {
        let image = try XCTUnwrap(TextRasterizer.draw(
            box,
            color: LoomTheme.rgb(0x112233),
            size: CGSize(width: width, height: height),
            scale: 2,
            inset: Insets(),
            align: .start,
            space: LoomRasterSpace.sRGB
        ))
        return try XCTUnwrap(image.dataProvider?.data as Data?)
    }

    private func assertBoxParity(_ actual: TextBox, _ expected: TextBox, width: CGFloat = 240, height: CGFloat = 64, label: String) throws {
        XCTAssertEqual(actual.size, expected.size, label)
        XCTAssertEqual(actual.origins, expected.origins, label)
        XCTAssertEqual(actual.truncated, expected.truncated, label)
        XCTAssertEqual(actual.wrapped, expected.wrapped, label)
        XCTAssertEqual(actual.lineHeight, expected.lineHeight, label)
        XCTAssertEqual(actual.lines.count, expected.lines.count, label)
        XCTAssertEqual(actual.drawnGlyphs, expected.drawnGlyphs, label)
        XCTAssertEqual(actual.drawnPositions, expected.drawnPositions, label)
        XCTAssertEqual(actual.inks, expected.inks, label)
        XCTAssertEqual(actual.backgroundInks, expected.backgroundInks, label)
        XCTAssertEqual(actual.emojis.count, expected.emojis.count, label)
        XCTAssertEqual(try renderPixels(actual, width: width, height: height), try renderPixels(expected, width: width, height: height), label)
    }

    private func richSpans() -> Value {
        .list([
            .record(["text": .string("Match ")]),
            .record(["text": .string("highlighted"), "color": .string("accent"), "weight": .string("semibold"), "background": .string("accent")]),
            .record(["text": .string(" preview with ")]),
            .record(["text": .string("link"), "link": .string("https://telegram.org")]),
            .record(["text": .string(" and trailing words that wrap or truncate nicely")]),
        ])
    }

    private func emojiSpans() -> Value {
        .list([
            .record(["text": .string("Hello ")]),
            .record(["text": .string("🔥"), "emoji": .string("emoji:1")]),
            .record(["text": .string(" world with ")]),
            .record(["text": .string("✨"), "emoji": .string("emoji:2")]),
            .record(["text": .string(" custom emoji and ")]),
            .record(["text": .string("bold"), "weight": .string("bold"), "color": .string("accent")]),
            .record(["text": .string(" ")]),
            .record(["text": .string("🚀"), "emoji": .string("emoji:3")]),
            .record(["text": .string(" across lines")]),
        ])
    }

    func testPrepareWithSharedGroupsMatchesSerialLayoutAndMergesDuplicateWidths() throws {
        let prepared = TextSystem(theme: .light)
        prepared.sharedBoxes = nil
        let direct = TextSystem(theme: .light)
        direct.sharedBoxes = nil

        let spans = richSpans()
        let emojis = emojiSpans()
        let keys: [TextKey] = [
            TextKey(text: "", font: FontSpec(size: 14), lineLimit: 1, align: .start, strike: false, underline: false, ink: .token("text"), spans: spans),
            TextKey(text: "", font: FontSpec(size: 14), lineLimit: 2, align: .start, strike: false, underline: false, ink: .token("text"), spans: spans),
            TextKey(text: "", font: FontSpec(size: 15), lineLimit: 0, align: .start, strike: false, underline: false, ink: .token("text"), spans: emojis),
            TextKey(text: "**Bold** and [a link](https://telegram.org) in a long preview sentence", font: FontSpec(size: 13), lineLimit: 1, align: .start, strike: false, underline: false, markdown: "bold", ink: .token("text"), boldInk: .token("accent")),
            TextKey(text: "**Bold** and [a link](https://telegram.org) in a long wrapped sentence", font: FontSpec(size: 13), lineLimit: 2, align: .center, strike: false, underline: false, markdown: "bold", ink: .token("text"), boldInk: .token("accent")),
            TextKey(text: "مرحبا بالعالم 123 — café 👩🏽‍💻 with trailing words", font: FontSpec(size: 14), lineLimit: 1, align: .start, strike: false, underline: false, naturalAlignment: true),
            TextKey(text: "First line\nSecond line with extra words to wrap", font: FontSpec(size: 13), lineLimit: 2, align: .start, strike: false, underline: false),
            TextKey(text: "Short", font: FontSpec(size: 13), lineLimit: 1, align: .end, strike: false, underline: false),
        ]

        var jobs: [(key: TextKey, widths: [CGFloat])] = keys.map { ($0, [140]) }
        jobs.append((keys[0], [140, 84]))
        jobs.append((keys[1], [96]))
        jobs.append((keys[3], [72]))

        prepared.prepare(jobs)

        let checkWidths: [Int: [CGFloat]] = [
            0: [.greatestFiniteMagnitude, 140, 84],
            1: [.greatestFiniteMagnitude, 140, 96],
            2: [.greatestFiniteMagnitude, 140],
            3: [.greatestFiniteMagnitude, 140, 72],
            4: [.greatestFiniteMagnitude, 140],
            5: [.greatestFiniteMagnitude, 140],
            6: [.greatestFiniteMagnitude, 140],
            7: [.greatestFiniteMagnitude, 140],
        ]

        for (index, widths) in checkWidths.sorted(by: { $0.key < $1.key }) {
            let key = keys[index]
            for width in widths {
                let actual = try XCTUnwrap(prepared.cachedBox(key, width: width), "missing prepared box \(index) @\(width)")
                let expected = try XCTUnwrap(direct.layout(key, width: width, generation: nil))
                try assertBoxParity(actual, expected, width: 240, height: 120, label: "key \(index) @\(width)")
            }
        }
    }

    func testTruncateNaturalMatchesColdShapingAcrossRichSpansAlignmentsAndThemeRecolor() throws {
        let warm = TextSystem(theme: .light)
        warm.sharedBoxes = nil
        let cold = TextSystem(theme: .light)
        cold.sharedBoxes = nil

        let spans = richSpans()
        let cases: [TextKey] = [
            TextKey(text: "", font: FontSpec(size: 14), lineLimit: 1, align: .start, strike: false, underline: false, ink: .token("text"), spans: spans, truncation: 0),
            TextKey(text: "", font: FontSpec(size: 14), lineLimit: 1, align: .center, strike: false, underline: false, ink: .token("text"), spans: spans, truncation: 1),
            TextKey(text: "", font: FontSpec(size: 14), lineLimit: 1, align: .end, strike: false, underline: false, ink: .token("text"), spans: spans, truncation: 2),
            TextKey(text: "**Bold** headline with a [link](https://telegram.org) that truncates", font: FontSpec(size: 13), lineLimit: 1, align: .start, strike: false, underline: false, markdown: "bold", ink: .token("text"), boldInk: .token("accent"), truncation: 0),
            TextKey(text: "مرحبا بالعالم 123 — long arabic title for truncation", font: FontSpec(size: 14), lineLimit: 1, align: .start, strike: false, underline: false, naturalAlignment: true),
        ]

        for (i, key) in cases.enumerated() {
            let natural = warm.box(for: key)
            let fullLine = try XCTUnwrap(natural.lines.first)
            for width: CGFloat in [12, 48, 96, 150] {
                let actual = try XCTUnwrap(warm.layout(key, width: width, generation: nil))
                let expected = try XCTUnwrap(cold.layout(key, width: width, generation: nil))
                try assertBoxParity(actual, expected, label: "truncateNatural \(i) @\(width)")
                if width >= 48 && actual.truncated {
                    XCTAssertTrue(actual.truncationSource === fullLine, "expected fast truncation reuse for case \(i) @\(width)")
                }
            }
        }

        let themedKey = cases[0]
        _ = warm.box(for: themedKey)
        warm.theme = .dark
        let recoloredNatural = try XCTUnwrap(warm.cachedBox(themedKey, width: .greatestFiniteMagnitude))
        XCTAssertNotNil(recoloredNatural.inkColors)
        let darkWarm = try XCTUnwrap(warm.layout(themedKey, width: 88, generation: nil))
        let darkCold = TextSystem(theme: .dark)
        darkCold.sharedBoxes = nil
        let darkExpected = try XCTUnwrap(darkCold.layout(themedKey, width: 88, generation: nil))
        try assertBoxParity(darkWarm, darkExpected, label: "recolored dark truncation")
    }

    func testRichLabelEmojiInternedAttributesMatchOverlappingFallback() throws {
        let theme = LoomTheme.light
        let font = theme.font(FontSpec(size: 15))
        let style = LoomCoreTextBackend.Style(font: font)
        let key = TextKey(text: "", font: FontSpec(size: 15), lineLimit: 0, align: .start, strike: false, underline: false, ink: .token("text"), spans: emojiSpans())
        let rich = TextSystem.spanText(key.spans, markdown: "", boldInk: nil)
        let built = LoomCoreTextBackend.richLabel(rich, key, style, font, theme: theme, scale: 2)
        let storage = built.label.bridged
        for emoji in rich.emojis {
            let attrs = storage.attributes(at: emoji.range.location, effectiveRange: nil)
            XCTAssertEqual(attrs[.foregroundColor] as? NSColor, NSColor.clear)
            XCTAssertNil(attrs[LoomCoreTextBackend.inkKey])
            XCTAssertEqual((attrs[.font] as? NSFont)?.pointSize, font.pointSize)
        }
        let plainAttrs = storage.attributes(at: 0, effectiveRange: nil)
        XCTAssertNotNil(plainAttrs[.foregroundColor])
        XCTAssertEqual(plainAttrs[LoomCoreTextBackend.inkKey] as? Int, 0)

        var styledEmoji = LoomRun(location: 0, length: 2)
        styledEmoji.emoji = "emoji:styled"
        styledEmoji.weight = "bold"
        styledEmoji.underline = true
        let styledRich = LoomRichText(string: "🔥x", runs: [styledEmoji])
        let styledBuilt = LoomCoreTextBackend.richLabel(styledRich, key, style, font, theme: theme, scale: 2)
        let styledAttrs = styledBuilt.label.bridged.attributes(at: 0, effectiveRange: nil)
        XCTAssertEqual(styledAttrs[.foregroundColor] as? NSColor, NSColor.clear)
        XCTAssertNil(styledAttrs[LoomCoreTextBackend.inkKey])
        XCTAssertEqual(styledAttrs[LoomCoreTextBackend.underlineKey] as? Bool, true)
    }

    func testLabelFastASCIIAndNewlinePredicates() {
        let font = NSFont.systemFont(ofSize: 13)
        XCTAssertTrue(LoomCoreTextBackend.Label("Hello", font: font).startsWithLetter)
        XCTAssertTrue(LoomCoreTextBackend.Label("Привет", font: font).startsWithLetter)
        XCTAssertFalse(LoomCoreTextBackend.Label("123", font: font).startsWithLetter)
        XCTAssertFalse(LoomCoreTextBackend.Label("", font: font).startsWithLetter)
        XCTAssertFalse(LoomCoreTextBackend.Label("Single line", font: font).containsNewline)
        XCTAssertTrue(LoomCoreTextBackend.Label("Line 1\nLine 2", font: font).containsNewline)
        XCTAssertTrue(LoomCoreTextBackend.Label("Line 1\rLine 2", font: font).containsNewline)
        XCTAssertTrue(LoomCoreTextBackend.Label("Line 1\u{2028}Line 2", font: font).containsNewline)
        XCTAssertFalse(LoomCoreTextBackend.Label("", font: font).containsNewline)
    }

    func testPrepareDeferredLearnsWrappedWidthsExceptDuringLiveResize() throws {
        let doc = try Document(data: LoomCompiler.compile("""
        VStack(alignment: .leading) {
            Text("A sufficiently long sentence that definitely wraps when constrained to a narrow column").id("long")
            Text("Hi").id("short")
        }.frame(width: 120)
        """).encoded())
        let view = LoomView(document: doc, theme: .light, frame: NSRect(x: 0, y: 0, width: 120, height: 200))
        view.updateNow()
        let long = try XCTUnwrap(view.element(id: "long"))
        let short = try XCTUnwrap(view.element(id: "short"))
        let system = TextSystem(theme: .light)
        system.sharedBoxes = nil
        let longKey = TextSystem.key(text: long.style.text, like: long)
        let shortKey = TextSystem.key(text: short.style.text, like: short)

        system.setLiveResizing(true)
        system.prepare([(longKey, [90]), (shortKey, [90])], exact: Set([0, 1]))
        system.learnWrappedWidth(long.node, longKey, 90)
        system.learnWrappedWidth(short.node, shortKey, 90)
        XCTAssertEqual(system.learnedWidths(long.node), [])
        XCTAssertEqual(system.learnedWidths(short.node), [])

        system.setLiveResizing(false)
        system.learnWrappedWidth(long.node, longKey, 90)
        system.learnWrappedWidth(short.node, shortKey, 90)
        XCTAssertEqual(system.learnedWidths(long.node), [90])
        XCTAssertEqual(system.learnedWidths(short.node), [])
    }

    func testPlainEllipsisCacheHandlesManyFontsAndReset() throws {
        let system = TextSystem(theme: .light)
        system.sharedBoxes = nil
        for step in 0..<72 {
            let size = CGFloat(10 + step)
            let key = TextKey(
                text: "A long preview string that always truncates across every font size in this test",
                font: FontSpec(size: size, weight: step.isMultiple(of: 2) ? "regular" : "semibold"),
                lineLimit: 1,
                align: .start,
                strike: false,
                underline: false
            )
            let box = try XCTUnwrap(system.layout(key, width: 80, generation: nil))
            XCTAssertTrue(box.truncated)
            let line = try XCTUnwrap(box.lines.first)
            let runs = try XCTUnwrap(CTLineGetGlyphRuns(line) as? [CTRun])
            let token = try XCTUnwrap(runs.first { (CTRunGetAttributes($0) as NSDictionary)[LoomCoreTextBackend.truncationTokenKey.rawValue] != nil })
            let tokenFont = try XCTUnwrap((CTRunGetAttributes(token) as NSDictionary)[kCTFontAttributeName as String] as? NSFont)
            XCTAssertEqual(tokenFont.pointSize, size, accuracy: 0.01)
        }
        system.reset()
        let afterResetKey = TextKey(text: "A long preview string that truncates after reset", font: FontSpec(size: 16), lineLimit: 1, align: .start, strike: false, underline: false)
        let box = try XCTUnwrap(system.layout(afterResetKey, width: 60, generation: nil))
        XCTAssertTrue(box.truncated)
    }

    func testCoreTextBackendForegroundColorAndFieldMetrics() throws {
        let cg = CGColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 0.8)
        let ns = NSColor(srgbRed: 0.7, green: 0.3, blue: 0.1, alpha: 1.0)
        let cgAttrs: NSDictionary = [kCTForegroundColorAttributeName as NSString: cg]
        let nsAttrs: NSDictionary = [NSAttributedString.Key.foregroundColor.rawValue as NSString: ns]
        XCTAssertEqual(LoomCoreTextBackend.foregroundColor(cgAttrs), cg)
        XCTAssertEqual(LoomCoreTextBackend.foregroundColor(nsAttrs), ns.cgColor)
        XCTAssertNil(LoomCoreTextBackend.foregroundColor([:]))

        let font = LoomTheme.light.font(FontSpec(size: 14))
        let metrics = try XCTUnwrap(TextSystem.fieldMetrics(font))
        XCTAssertGreaterThan(metrics.height, 0)
        XCTAssertGreaterThan(metrics.baseline, 0)
        XCTAssertLessThanOrEqual(metrics.baseline, metrics.height)
    }
}
