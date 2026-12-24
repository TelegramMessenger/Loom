import XCTest
@testable import LoomCore
@testable import LoomCompiler
@testable import LoomUI

final class PortableTextTests: XCTestCase {
    private final class Shaper: LoomTextShaper {
        func clusters(of text: String, style: LoomClusterStyle) -> [LoomGlyphCluster] {
            text.utf16.indices.enumerated().map { LoomGlyphCluster(range: NSRange(location: $0.offset, length: 1), advance: 10 + style.kern) }
        }
    }

    private let font = LoomFont.systemFont(ofSize: 10)

    private func text(_ string: String, kern: CGFloat = 0) -> LoomClusterText {
        LoomClusterText([.init(string, style: LoomClusterStyle(font: font, kern: kern))], shaper: Shaper())
    }

    func testWrapsAtWordsAndStacksBaselines() throws {
        let shape = try XCTUnwrap(LoomStackedLines(text("one two three"), maxWidth: 80))
        XCTAssertEqual(shape.lines.map(\.characterRange), [NSRange(location: 0, length: 8), NSRange(location: 8, length: 5)])
        XCTAssertEqual(shape.size.width, 70)
        XCTAssertFalse(shape.truncated)
        XCTAssertEqual(shape.origins[1].y - shape.origins[0].y, shape.size.height / 2)
        XCTAssertEqual(shape.origins.map(\.x), [0, 0])
    }

    func testAlignsLinesInsideTheWidestOne() throws {
        let centered = try XCTUnwrap(LoomStackedLines(text("one two three"), maxWidth: 80, alignment: .center))
        XCTAssertEqual(centered.origins.map(\.x), [0, 10])
        let trailing = try XCTUnwrap(LoomStackedLines(text("one two three"), maxWidth: 80, alignment: .trailing))
        XCTAssertEqual(trailing.origins.map(\.x), [0, 20])
    }

    func testLineLimitAndSingleLineTruncate() throws {
        let limited = try XCTUnwrap(LoomStackedLines(text("one two three"), maxWidth: 80, lineLimit: 1))
        XCTAssertTrue(limited.truncated)
        XCTAssertEqual(limited.lines.count, 1)
        XCTAssertLessThanOrEqual(limited.size.width, 80)
        let single = try XCTUnwrap(LoomStackedLines(text("one two three"), maxWidth: 50, mode: .singleLine))
        XCTAssertTrue(single.truncated)
        XCTAssertLessThanOrEqual(single.size.width, 50)
        let fitting = try XCTUnwrap(LoomStackedLines(text("one"), maxWidth: 50, lineLimit: 1))
        XCTAssertFalse(fitting.truncated)
    }

    func testRejectsEmptyTextAndUnusableWidths() {
        XCTAssertNil(LoomStackedLines(text(""), maxWidth: 80))
        XCTAssertNil(LoomStackedLines(text("a"), maxWidth: 0))
        XCTAssertNil(LoomStackedLines(text("a"), maxWidth: .infinity))
    }

    func testHardBreaksKeepEveryCharacter() throws {
        let shape = try XCTUnwrap(LoomStackedLines(text("a\n\nb\n"), maxWidth: 80))
        XCTAssertEqual(shape.lines.reduce(0) { $0 + $1.characterRange.length }, 5)
        XCTAssertEqual(shape.lines.count, 3)
    }

    func testEstimatedShaperCoversEveryUnitAndKnowsDirections() {
        let string = "Hi 👨‍👩‍👧 漢 שלום\n"
        let clusters = LoomEstimatedTextShaper().clusters(of: string, style: LoomClusterStyle(font: font))
        XCTAssertEqual(clusters.reduce(0) { $0 + $1.range.length }, string.utf16.count)
        XCTAssertEqual(clusters.last?.advance, 0)
        XCTAssertEqual(clusters.filter(\.rightToLeft).count, 4)
    }

    #if !canImport(CoreGraphics)
    private func ink(_ source: String, theme: LoomTheme = .light, labels: [String: LoomCoreTextBackend.Label] = [:]) throws -> LoomContextInk {
        let ink = LoomContextInk(document: try LoomCompiler.compile(source))
        ink.prepare(state: [:], size: CGSize(width: 200, height: 100), theme: theme, images: [:], labels: labels)
        return ink
    }

    func testInkLaysOutADocumentAndReportsItsParts() throws {
        let ink = try ink("""
        VStack {
            Rect().frame(width: 40, height: 20).corner(6).id("box")
        }.padding(5)
        """)
        let box = try XCTUnwrap(ink.geometry(of: "box"))
        XCTAssertEqual(box.frame.size, CGSize(width: 40, height: 20))
        XCTAssertEqual(box.topLeading, 6)
        XCTAssertNil(ink.geometry(of: "missing"))
        XCTAssertGreaterThanOrEqual(ink.size.height, 30)
    }

    private final class Backend: LoomInkBackend {
        var scenes: [LoomInkScene] = []
        func image(of picture: LoomVectorPicture) -> LoomPixelImage? { nil }
        func image(of scene: LoomInkScene, width: Int, height: Int, space: LoomColorSpace?, over previous: LoomPixelImage?) -> LoomPixelImage? {
            scenes.append(scene)
            return LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: [UInt8](repeating: 0, count: width * height * 4))
        }
        func draw(_ scene: LoomInkScene, in context: LoomDrawingContext, dirtyRect: CGRect) -> Bool { false }
    }

    func testInkAsksTheHostForPixels() throws {
        let ink = try ink("Rect().frame(width: 40, height: 20)")
        XCTAssertNil(ink.renderedImage(scale: 2))
        let backend = Backend()
        LoomPictureBackends.current = backend
        defer { LoomPictureBackends.current = nil }
        let image = try XCTUnwrap(ink.renderedImage(scale: 2))
        XCTAssertEqual(image.width, Int(ink.size.width * 2))
        XCTAssertEqual(backend.scenes.first?.frame.size, ink.size)
        XCTAssertNil(ink.renderedImage(scale: 1, over: image))
    }

    func testLabelKeepsRunsColorsAndSpacers() throws {
        LoomTextShapers.current = Shaper()
        defer { LoomTextShapers.reset() }
        var spacer = LoomCoreTextBackend.Label.Span(" ", font: font)
        spacer.spacer = .init(width: 33, ascent: 5, descent: 1)
        let label = LoomCoreTextBackend.Label(spans: [.init("ab", font: font, color: .white), spacer, .init("c", font: font)])
        XCTAssertEqual(label.string, "ab c")
        XCTAssertEqual(label.line.metrics.width, 63)
        XCTAssertEqual(label.firstColor, .white)
        XCTAssertEqual(label.foreground(at: 3), .black)
        XCTAssertNil(label.foreground(at: 4))
        XCTAssertEqual(label.replacingForeground(.clear).foreground(at: 3), .clear)
        XCTAssertEqual(label, LoomCoreTextBackend.Label(input: label.bridged))
        let layout = try XCTUnwrap(label.layout(width: 100))
        XCTAssertEqual(layout.lines.count, 1)
        XCTAssertEqual(layout.string.length, 4)
        XCTAssertFalse(layout.measuredGlyphInk().bounds.isEmpty)
    }

    func testLabelLayoutReusesAnEqualRequest() {
        let label = LoomCoreTextBackend.Label("hello world", font: font)
        let first = LoomCoreTextBackend.LabelLayout(label, width: 40)
        XCTAssertTrue(LoomCoreTextBackend.LabelLayout.reusing(first, label, width: 40) === first)
        XCTAssertFalse(LoomCoreTextBackend.LabelLayout.reusing(first, label, width: 41) === first)
        XCTAssertLessThanOrEqual(first.firstLineWidth, 40)
    }

    func testMarkdownLabelMarksBoldAndLinks() {
        let bold = LoomFont.boldSystemFont(ofSize: 10)
        let label = LoomCoreTextBackend.Label.markdown("a **b** [c](d)", font: font, boldFont: bold, color: .black, linkColor: .white)
        XCTAssertEqual(label.string, "a b c")
        XCTAssertEqual(label.bridged.attribute(.font, at: 2, effectiveRange: nil) as? LoomFont, bold)
        XCTAssertEqual(label.bridged.attribute(.link, at: 4, effectiveRange: nil) as? String, "d")
        XCTAssertEqual(label.foreground(at: 4), .white)
    }
    #endif
}
