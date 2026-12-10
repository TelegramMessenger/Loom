import Foundation
import XCTest
import LoomGeometry
@testable import LoomCore
@testable import LoomUICore
@testable import LoomUIWindows

private final class Drawn: LoomCoreLayer {
    var paint: ((LoomGraphicsContext) -> Void)?

    override func draw(in ctx: LoomGraphicsContext) {
        paint?(ctx)
    }
}

final class TextBoxDrawingTests: PixelTestCase {
    private let white = LoomCoreColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

    private func drawn(on background: LoomCoreColor? = nil, _ paint: @escaping (LoomGraphicsContext) -> Void) throws -> Image {
        try render { root in
            let layer = Drawn()
            layer.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
            layer.backgroundColor = background
            layer.paint = paint
            layer.setNeedsDisplay()
            root.addSublayer(layer)
        }
    }

    private func style(_ ink: LoomTextInk, index: Int? = nil) -> LoomTextStyle {
        var style = LoomTextStyle(font: LoomDirectWriteFont(name: "Courier New", size: 20)!, ink: ink)
        style.inkIndex = index
        return style
    }

    private func box(_ runs: [LoomTextRun], breaks: [Int], origins: [CGPoint], underline: Bool = false) -> TextBox {
        let shaper = LoomTextShaper(runs: runs)
        let text = runs.map(\.text).joined()
        var start = 0
        var lines: [LoomTextLine] = []
        for end in breaks {
            lines.append(shaper.line(from: start, count: end - start))
            start = end
        }
        let key = TextKey(text: text, font: FontSpec(), lineLimit: 0, align: .start, strike: false, underline: underline)
        let box = TextBox(key: key, width: 200, lines: lines, origins: origins, size: CGSize(width: 200, height: 100))
        box.string = text as NSString
        box.lineHeight = 24
        return box
    }

    private func count(_ image: Image, _ x: ClosedRange<Int>, _ y: ClosedRange<Int>, _ test: (Int, Int, Int) -> Bool) -> Int {
        var n = 0
        for py in y {
            for px in x where test(image.red(px, py), image.green(px, py), image.blue(px, py)) { n += 1 }
        }
        return n
    }

    private func isRed(_ r: Int, _ g: Int, _ b: Int) -> Bool { r > 200 && g < 60 && b < 60 }
    private func isGreen(_ r: Int, _ g: Int, _ b: Int) -> Bool { g > 200 && r < 60 && b < 60 }
    private func isBlue(_ r: Int, _ g: Int, _ b: Int) -> Bool { b > 200 && r < 60 && g < 60 }
    private func isDark(_ r: Int, _ g: Int, _ b: Int) -> Bool { r < 60 && g < 60 && b < 60 }

    func testEachLineStandsOnItsOwnBaseline() throws {
        let lines = box([LoomTextRun(text: "HHH HHH", style: style(.context))], breaks: [4, 7], origins: [CGPoint(x: 10, y: 50), CGPoint(x: 10, y: 90)])
        let image = try drawn { lines.draw(in: $0, color: self.red) }
        XCTAssertGreaterThan(count(image, 10...46, 38...49, isRed), 30)
        XCTAssertGreaterThan(count(image, 10...46, 78...89, isRed), 30)
        XCTAssertEqual(count(image, 0...199, 52...74, isRed), 0)
        XCTAssertEqual(count(image, 0...199, 92...199, isRed), 0)
        XCTAssertEqual(count(image, 50...199, 0...199, isRed), 0)
    }

    private func inked() -> TextBox {
        box([LoomTextRun(text: "HHH", style: style(.color(green), index: 0)),
             LoomTextRun(text: " HHH", style: style(.context)),
             LoomTextRun(text: " HHH", style: style(.none))], breaks: [11], origins: [CGPoint(x: 10, y: 50)])
    }

    func testRunsTakeTheirInkTheFillOrBlack() throws {
        let box = inked()
        let image = try drawn(on: white) { box.draw(in: $0, color: self.red) }
        XCTAssertGreaterThan(count(image, 10...46, 38...49, isGreen), 30)
        XCTAssertGreaterThan(count(image, 58...94, 38...49, isRed), 30)
        XCTAssertGreaterThan(count(image, 106...142, 38...49, isDark), 30)
        XCTAssertEqual(count(image, 10...46, 38...49, isRed), 0)
    }

    func testARecolouredBoxTakesItsInkColoursAndTheFillForTheRest() throws {
        let box = inked()
        box.inkColors = [blue]
        let image = try drawn(on: white) { box.draw(in: $0, color: self.red) }
        XCTAssertGreaterThan(count(image, 10...46, 38...49, isBlue), 30)
        XCTAssertEqual(count(image, 10...46, 38...49, isGreen), 0)
        XCTAssertGreaterThan(count(image, 58...94, 38...49, isRed), 30)
        XCTAssertGreaterThan(count(image, 106...142, 38...49, isRed), 30)
        XCTAssertEqual(count(image, 106...142, 38...49, isDark), 0)
    }

    func testAClearInkDrawsNothing() throws {
        let box = inked()
        box.inkColors = [LoomCoreColor(srgbRed: 0, green: 0, blue: 1, alpha: 0)]
        let image = try drawn { box.draw(in: $0, color: self.red) }
        XCTAssertEqual(count(image, 10...46, 30...55) { r, g, b in r + g + b > 60 }, 0)
        XCTAssertGreaterThan(count(image, 58...94, 38...49, isRed), 30)
    }

    private func spoiled() -> TextBox {
        let box = box([LoomTextRun(text: "HHH HHH", style: style(.context))], breaks: [7], origins: [CGPoint(x: 10, y: 50)])
        box.spoilers = [NSRange(location: 4, length: 3)]
        return box
    }

    func testASpoilerHidesItsGlyphsShowsThemOrShowsOnlyThem() throws {
        for (mode, first, second) in [(TextBox.SpoilerMode.hidden, true, false), (.shown, true, true), (.only, false, true)] {
            let box = spoiled()
            let image = try drawn { box.draw(in: $0, color: self.red, spoiler: mode) }
            XCTAssertEqual(count(image, 10...46, 38...49, isRed) > 30, first, "\(mode)")
            XCTAssertEqual(count(image, 58...94, 38...49, isRed) > 30, second, "\(mode)")
            XCTAssertEqual(count(image, 58...94, 30...55) { r, _, _ in r > 30 } == 0, !second, "\(mode)")
        }
    }

    private func underlined(_ ink: LoomTextInk, index: Int? = nil, key: Bool = true) -> TextBox {
        var first = style(ink, index: index)
        first.underline = true
        return box([LoomTextRun(text: "HHH", style: first), LoomTextRun(text: " HHH", style: style(.context))], breaks: [7],
                   origins: [CGPoint(x: 10, y: 50)], underline: key)
    }

    func testAnUnderlineRunsUnderItsRunOnePixelBelowTheBaseline() throws {
        let box = underlined(.context)
        let image = try drawn { box.draw(in: $0, color: self.red) }
        XCTAssertEqual(image.row(51, "R"), 10...46)
        XCTAssertNil(image.row(52, "R"))
        XCTAssertEqual(count(image, 0...199, 50...50, isRed), 0)
    }

    func testAnUnderlineTakesItsRunsInk() throws {
        let inked = underlined(.color(green), index: 0)
        XCTAssertEqual(try drawn { inked.draw(in: $0, color: self.red) }.row(51, "G"), 10...46)
        inked.inkColors = [blue]
        XCTAssertEqual(try drawn { inked.draw(in: $0, color: self.red) }.row(51, "B"), 10...46)
    }

    func testAKeyWithoutUnderlinesDrawsNone() throws {
        let box = underlined(.context, key: false)
        let image = try drawn { box.draw(in: $0, color: self.red) }
        XCTAssertNil(image.row(51, "R"))
    }

    func testQuotesDrawUnderTheGlyphsAndStrikesOverThem() throws {
        let box = box([LoomTextRun(text: "HHH", style: style(.context))], breaks: [3], origins: [CGPoint(x: 10, y: 50)])
        box.quotes = [TextQuote(frame: CGRect(x: 0, y: 30, width: 60, height: 30), color: green)]
        box.legacyStrikes = [LoomLegacyStrike(range: NSRange(location: 0, length: 3), cap: 12, ink: nil, color: blue)]
        let image = try drawn { box.draw(in: $0, color: self.red) }
        XCTAssertEqual(image.name(1, 45), "G")
        XCTAssertGreaterThan(count(image, 10...46, 38...42, isRed), 10)
        XCTAssertEqual(image.row(44, "B"), 10...46)
    }

    private func highlighted(badge: Bool = false) -> TextBox {
        let box = box([LoomTextRun(text: "HHH HHH", style: style(.context))], breaks: [7], origins: [CGPoint(x: 10, y: 50)])
        box.backgrounds = [(NSRange(location: 4, length: 3), green, 15, 5, badge, false, 4)]
        return box
    }

    func testAHighlightIsARoundedRectUnderItsRunsGlyphsPaddedBeforeIt() throws {
        let box = highlighted()
        let image = try drawn { box.draw(in: $0, color: self.red) }
        XCTAssertEqual(image.row(51, "G"), 54...93)
        XCTAssertEqual(image.column(57, "G"), 34...55)
        XCTAssertNotEqual(image.name(54, 34), "G")
        XCTAssertGreaterThan(count(image, 58...94, 38...49, isRed), 30)
        XCTAssertEqual(count(image, 0...53, 0...199, isGreen), 0)
    }

    func testABadgeIsAPillTheHeightOfItsLine() throws {
        let box = highlighted(badge: true)
        let m = box.lines[0].metrics
        let height = m.ascent + m.descent + m.leading + TextBox.badgeGrow
        let image = try drawn { box.draw(in: $0, color: self.red) }
        XCTAssertEqual(image.row(45, "G")?.lowerBound, 58)
        let right = try XCTUnwrap(image.row(45, "G")?.upperBound)
        XCTAssertEqual(CGFloat(right), 94 + TextBox.badgeTrail - 1, accuracy: 1)
        let column = try XCTUnwrap(image.column(77, "G"))
        XCTAssertEqual(CGFloat(column.lowerBound), 45 - height / 2, accuracy: 1)
        XCTAssertEqual(CGFloat(column.upperBound), 45 + height / 2 - 1, accuracy: 1)
        XCTAssertNotEqual(image.name(60, column.lowerBound + 1), "G")
    }

    func testAdjacentBlocksOfOneColourDrawAsOneShape() throws {
        let box = box([LoomTextRun(text: "HHH HHH", style: style(.context))], breaks: [4, 7], origins: [CGPoint(x: 10, y: 50), CGPoint(x: 10, y: 74)])
        box.backgrounds = [(NSRange(location: 0, length: 4), green, 15, 5, false, true, 4), (NSRange(location: 4, length: 3), green, 15, 5, false, true, 4)]
        let image = try drawn { box.draw(in: $0, color: self.red) }
        XCTAssertEqual(image.name(6, 58), "G")
        XCTAssertEqual(image.row(58, "G"), 5...50)
        XCTAssertNotEqual(image.name(5, 34), "G")
        XCTAssertNotEqual(image.name(5, 82), "G")
        XCTAssertGreaterThan(count(image, 10...46, 38...49, isRed), 30)
        XCTAssertGreaterThan(count(image, 10...46, 62...73, isRed), 30)
    }

    private func blockAlpha(_ lines: [CGRect]) throws -> (Int, Int) -> Int {
        let image = try drawn(on: white) { ctx in
            ctx.translateBy(x: 10, y: 10)
            TextBox.fillBlock(LoomTextGeometry.blockShape(lines), color: LoomCoreColor(gray: 0, alpha: 0.5), in: ctx)
        }
        return { x, y in 255 - image.red(x + 10, y + 10) }
    }

    func testABlockIsOneTranslucentShapeWithRoundedOuterAndConcaveInnerCorners() throws {
        let alpha = try blockAlpha([CGRect(x: 0, y: 0, width: 100, height: 15), CGRect(x: 0, y: 16, width: 180, height: 15)])
        XCTAssertEqual(alpha(50, 2), 128, accuracy: 2)
        XCTAssertEqual(alpha(50, 15), 128, accuracy: 2)
        XCTAssertEqual(alpha(150, 25), 128, accuracy: 2)
        XCTAssertEqual(alpha(-5, -3), 0)
        XCTAssertEqual(alpha(184, 32), 0)
        XCTAssertEqual(alpha(106, 12), 128, accuracy: 2)
        XCTAssertEqual(alpha(109, 9), 0)
        XCTAssertEqual(alpha(150, 5), 0)
        XCTAssertEqual(alpha(-7, 11), 0)
    }

    func testABlockOfOneLineIsAPill() throws {
        let alpha = try blockAlpha([CGRect(x: 0, y: 0, width: 100, height: 15)])
        XCTAssertEqual(alpha(50, 7), 128, accuracy: 2)
        XCTAssertEqual(alpha(-4, -2), 0)
        XCTAssertEqual(alpha(-4, 7), 128, accuracy: 30)
    }

    func testASelectionIsARoundedShapeUnderItsRange() throws {
        let box = box([LoomTextRun(text: "HHH HHH", style: style(.context))], breaks: [7], origins: [CGPoint(x: 10, y: 50)])
        let range = NSRange(location: 4, length: 3)
        let image = try drawn { box.draw(in: $0, color: self.red, selection: (range, self.green)) }
        let rect = try XCTUnwrap(box.selectionRects(range).first)
        XCTAssertEqual(image.row(51, "G"), 58...93)
        let column = try XCTUnwrap(image.column(76, "G"))
        XCTAssertEqual(CGFloat(column.lowerBound), rect.minY, accuracy: 1)
        XCTAssertEqual(CGFloat(column.upperBound), rect.maxY - 1, accuracy: 1)
        XCTAssertNotEqual(image.name(58, column.lowerBound + 1), "G")
        XCTAssertGreaterThan(count(image, 58...94, 38...49, isRed), 30)
    }

    func testABoxsInkIsWhereItsGlyphsDraw() throws {
        let box = box([LoomTextRun(text: "Hg", style: style(.context))], breaks: [2], origins: [CGPoint(x: 10, y: 50)])
        let ink = try XCTUnwrap(box.ink())
        let image = try drawn { box.draw(in: $0, color: self.red) }
        let shown = { (x: Int, y: Int) in image.red(x, y) > 20 }
        let xs = (0..<200).filter { x in (0..<200).contains { shown(x, $0) } }
        let ys = (0..<200).filter { y in (0..<200).contains { shown($0, y) } }
        XCTAssertEqual(ink.minX, CGFloat(try XCTUnwrap(xs.first)), accuracy: 1.5)
        XCTAssertEqual(ink.maxX, CGFloat(try XCTUnwrap(xs.last)) + 1, accuracy: 1.5)
        XCTAssertEqual(ink.minY, CGFloat(try XCTUnwrap(ys.first)), accuracy: 1.5)
        XCTAssertEqual(ink.maxY, CGFloat(try XCTUnwrap(ys.last)) + 1, accuracy: 1.5)
        XCTAssertGreaterThan(ink.maxY, 52)
    }

    func testADecoratedBoxsInkCoversItsLinesAndAFilledBoxHasNone() throws {
        let plain = try XCTUnwrap(underlined(.context, key: false).ink())
        let box = underlined(.context)
        let ink = try XCTUnwrap(box.ink())
        XCTAssertEqual(ink.maxY, 50 + box.lines[0].metrics.descent, accuracy: 1e-3)
        XCTAssertLessThan(plain.maxY, 52)
        XCTAssertNil(highlighted().ink())
    }

    private func liveBox() -> TextBox {
        let lines = box([LoomTextRun(text: "Hg Hg", style: style(.context))], breaks: [5], origins: [CGPoint(x: 0, y: 18)])
        let box = TextBox(key: lines.key, width: 100, lines: lines.lines, origins: lines.origins, size: CGSize(width: lines.lines[0].width, height: 24))
        box.string = lines.string
        box.lineHeight = 24
        return box
    }

    private func live(_ box: TextBox, bounds: CGRect, inset: Insets, align: Align) -> LiveTextLayer {
        let (frame, at) = LoomTextPlacement.liveFrame(box, bounds: bounds, inset: inset, align: align, ink: box.ink())
        let layer = LiveTextLayer()
        layer.frame = frame
        layer.offset = CGPoint(x: at.x - frame.minX, y: at.y - frame.minY)
        layer.box = box
        layer.color = red
        layer.setNeedsDisplay()
        return layer
    }

    func testALiveLayerDrawsItsBoxWhereTheBoxIsPlaced() throws {
        let bounds = CGRect(x: 0, y: 0, width: 160, height: 100)
        let inset = Insets(top: 10, leading: 20, bottom: 30, trailing: 5)
        for (align, x) in [(Align.start, CGFloat(20)), (.center, 57), (.end, 95)] {
            let box = liveBox()
            let origin = LoomTextPlacement.origin(box, bounds: bounds, inset: inset, align: align)
            XCTAssertEqual(origin.x, x, accuracy: 0.6, "\(align)")
            XCTAssertEqual(origin.y, 28, "\(align)")
            let direct = try drawn { ctx in
                ctx.translateBy(x: origin.x, y: origin.y)
                box.draw(in: ctx, color: self.red)
            }
            let image = try render { $0.addSublayer(self.live(box, bounds: bounds, inset: inset, align: align)) }
            XCTAssertGreaterThan(count(direct, 0...199, 0...199, isRed), 30, "\(align)")
            XCTAssertEqual(image.pixels, direct.pixels, "\(align)")
        }
    }

    func testALiveFrameTakesInInkPastTheBoxWithinTheOutset() {
        let box = liveBox()
        let bounds = CGRect(x: 0, y: 0, width: 160, height: 24)
        let plain = LoomTextPlacement.liveFrame(box, bounds: bounds, inset: Insets(leading: 20), align: .start, ink: nil).frame
        XCTAssertEqual(plain.minX, 18)
        let over = LoomTextPlacement.liveFrame(box, bounds: bounds, inset: Insets(leading: 20), align: .start, ink: CGRect(x: -6, y: 0, width: 80, height: 20)).frame
        XCTAssertEqual(over.minX, 12)
        let far = LoomTextPlacement.liveFrame(box, bounds: bounds, inset: Insets(leading: 20), align: .start, ink: CGRect(x: -60, y: 0, width: 80, height: 20)).frame
        XCTAssertEqual(far.minX, -2)
    }
}
