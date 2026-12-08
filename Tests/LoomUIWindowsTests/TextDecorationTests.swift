import Foundation
import XCTest
import LoomGeometry
@testable import LoomCore
@testable import LoomUICore
@testable import LoomUIWindows

private final class Decorated: LoomCoreLayer {
    var paint: ((LoomGraphicsContext) -> Void)?

    override func draw(in ctx: LoomGraphicsContext) {
        paint?(ctx)
    }
}

final class TextDecorationTests: PixelTestCase {
    private func drawn(_ paint: @escaping (LoomGraphicsContext) -> Void) throws -> Image {
        try render { root in
            let layer = Decorated()
            layer.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
            layer.paint = paint
            layer.setNeedsDisplay()
            root.addSublayer(layer)
        }
    }

    private func box(_ text: String, origins: [CGPoint] = [CGPoint(x: 10, y: 50)]) -> TextBox {
        let line = LoomTextLine(text, style: LoomTextStyle(font: LoomDirectWriteFont(name: "Courier New", size: 20)!))
        let key = TextKey(text: text, font: FontSpec(), lineLimit: 0, align: .start, strike: false, underline: false)
        let box = TextBox(key: key, width: 200, lines: [line], origins: origins, size: CGSize(width: line.width, height: 60))
        box.string = text as NSString
        return box
    }

    func testAQuoteIsATintedBoxWithARoundedBar() throws {
        let quoted = box("")
        quoted.quotes = [TextQuote(frame: CGRect(x: 20, y: 20, width: 100, height: 60), color: red)]
        let image = try drawn { quoted.drawQuotes(in: $0) }
        XCTAssertEqual(image.red(60, 50), 26, accuracy: 3)
        XCTAssertEqual(image.green(60, 50), 0)
        XCTAssertEqual(image.row(50, "R"), 20...22)
        XCTAssertEqual(image.name(21, 21), "R")
        XCTAssertLessThan(image.red(20, 20), 200)
        XCTAssertLessThan(image.red(20, 79), 200)
        XCTAssertEqual(image.name(22, 20), "R")
    }

    func testASecondColourDrawsSlantedDashesDownTheBar() throws {
        let quoted = box("")
        quoted.quotes = [TextQuote(frame: CGRect(x: 20, y: 20, width: 100, height: 60), color: red, secondary: green)]
        let image = try drawn { quoted.drawQuotes(in: $0) }
        XCTAssertEqual(image.name(21, 31), "G")
        XCTAssertEqual(image.name(21, 40), "R")
        XCTAssertEqual(image.name(21, 49), "G")
        XCTAssertEqual(image.name(21, 58), "R")
    }

    func testALegacyStrikeCrossesItsRangeAtHalfTheCapHeight() throws {
        let struck = box("aaa bbb ccc")
        struck.legacyStrikes = [LoomLegacyStrike(range: NSRange(location: 4, length: 3), cap: 12, ink: nil, color: nil)]
        let image = try drawn { struck.drawLegacyStrikes(color: self.red, in: $0) }
        XCTAssertEqual(image.row(44, "R"), 58...94)
        XCTAssertNil(image.row(43, "R"))
        XCTAssertNil(image.row(45, "R"))
    }

    func testAStrikeTakesItsInkThenItsColourThenTheBoxColour() throws {
        let struck = box("aaa bbb ccc")
        struck.inkColors = [blue]
        struck.legacyStrikes = [LoomLegacyStrike(range: NSRange(location: 0, length: 3), cap: 12, ink: 0, color: green),
                                LoomLegacyStrike(range: NSRange(location: 4, length: 3), cap: 20, ink: nil, color: green),
                                LoomLegacyStrike(range: NSRange(location: 8, length: 3), cap: 28, ink: nil, color: nil)]
        let image = try drawn { struck.drawLegacyStrikes(color: self.red, in: $0) }
        XCTAssertEqual(image.row(44, "B"), 10...46)
        XCTAssertEqual(image.row(40, "G"), 58...94)
        XCTAssertEqual(image.row(36, "R"), 106...142)
    }

    func testAStrikeOverTwoLinesCrossesEach() throws {
        let shaper = LoomTextShaper(runs: [LoomTextRun(text: "aaa bbb ccc", style: LoomTextStyle(font: LoomDirectWriteFont(name: "Courier New", size: 20)!))])
        let line = shaper.line(from: 0, count: 8), second = shaper.line(from: 8, count: 3)
        let key = TextKey(text: "aaa bbb ccc", font: FontSpec(), lineLimit: 0, align: .start, strike: false, underline: false)
        let struck = TextBox(key: key, width: 200, lines: [line, second], origins: [CGPoint(x: 10, y: 50), CGPoint(x: 10, y: 90)], size: CGSize(width: line.width, height: 100))
        struck.string = "aaa bbb ccc"
        struck.legacyStrikes = [LoomLegacyStrike(range: NSRange(location: 4, length: 7), cap: 12, ink: nil, color: nil)]
        let image = try drawn { struck.drawLegacyStrikes(color: self.red, in: $0) }
        XCTAssertEqual(image.row(44, "R"), 58...106)
        XCTAssertEqual(image.row(84, "R"), 10...46)
    }
}
