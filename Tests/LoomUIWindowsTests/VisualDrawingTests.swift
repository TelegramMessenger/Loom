import Foundation
import XCTest
import LoomGeometry
import LoomGraphics
@testable import LoomUICore
@testable import LoomUIWindows

private final class Painted: LoomCoreLayer {
    var paint: ((LoomGraphicsContext) -> Void)?

    override func draw(in ctx: LoomGraphicsContext) {
        paint?(ctx)
    }
}

final class VisualDrawingTests: PixelTestCase {
    private func painted(_ frame: CGRect, _ paint: @escaping (LoomGraphicsContext) -> Void) -> Painted {
        let layer = Painted()
        layer.frame = frame
        layer.paint = paint
        layer.setNeedsDisplay()
        return layer
    }

    func testADrawnLayerFillsInItsOwnSpace() throws {
        let image = try render { root in
            root.addSublayer(painted(CGRect(x: 20, y: 30, width: 100, height: 50)) { ctx in
                ctx.setFillColor(self.red)
                ctx.fill(CGRect(x: 10, y: 10, width: 30, height: 20))
                ctx.setFillColor(self.green)
                ctx.addRect(CGRect(x: 60, y: 0, width: 20, height: 10))
                ctx.fillPath()
            })
        }
        assertSpan(image.row(50, "R"), 30...59)
        assertSpan(image.column(45, "R"), 40...59)
        assertSpan(image.row(35, "G"), 80...99)
        assertSpan(image.column(90, "G"), 30...39)
    }

    func testScaledContentsKeepTheirPlace() throws {
        let image = try render { root in
            let layer = painted(CGRect(x: 20, y: 30, width: 100, height: 50)) { ctx in
                ctx.setFillColor(self.red)
                ctx.fill(CGRect(x: 10, y: 10, width: 30, height: 20))
            }
            layer.contentsScale = 2
            root.addSublayer(layer)
        }
        assertSpan(image.row(50, "R"), 30...59)
        assertSpan(image.column(45, "R"), 40...59)
    }

    func testAClipLastsUntilItsStateIsRestored() throws {
        let image = try render { root in
            root.addSublayer(painted(CGRect(x: 0, y: 0, width: 100, height: 100)) { ctx in
                ctx.saveGState()
                ctx.clip(to: CGRect(x: 20, y: 0, width: 20, height: 50))
                ctx.setFillColor(self.red)
                ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
                ctx.restoreGState()
                ctx.setFillColor(self.green)
                ctx.fill(CGRect(x: 0, y: 60, width: 100, height: 20))
            })
        }
        assertSpan(image.row(25, "R"), 20...39)
        XCTAssertNil(image.row(55, "R"))
        assertSpan(image.row(70, "G"), 0...99)
    }

    func testAStrokeUnderAStretchIsWiderAcrossTheStretch() throws {
        let image = try render { root in
            root.addSublayer(painted(CGRect(x: 0, y: 0, width: 200, height: 200)) { ctx in
                ctx.scaleBy(x: 4, y: 1)
                ctx.setStrokeColor(self.red)
                ctx.setLineWidth(4)
                ctx.move(to: CGPoint(x: 10, y: 20))
                ctx.addLine(to: CGPoint(x: 10, y: 80))
                ctx.move(to: CGPoint(x: 20, y: 120))
                ctx.addLine(to: CGPoint(x: 40, y: 120))
                ctx.strokePath()
            })
        }
        assertSpan(image.row(50, "R"), 32...47)
        assertSpan(image.column(120, "R"), 118...121)
    }

    private func corner(miterLimit: CGFloat) throws -> Image {
        try render { root in
            root.addSublayer(painted(CGRect(x: 0, y: 0, width: 200, height: 200)) { ctx in
                ctx.setStrokeColor(self.red)
                ctx.setLineWidth(10)
                ctx.setMiterLimit(miterLimit)
                ctx.move(to: CGPoint(x: 30, y: 100))
                ctx.addLine(to: CGPoint(x: 150, y: 100))
                ctx.addLine(to: CGPoint(x: 30, y: 100 - 120 * tan(CGFloat.pi / 12)))
                ctx.strokePath()
            })
        }
    }

    func testTheMiterLimitIsCoreGraphicsRatioToTheFullWidth() throws {
        let mitered = try corner(miterLimit: 8)
        XCTAssertEqual(mitered.name(165, 102), "R")
        XCTAssertEqual(mitered.name(180, 104), "R")
        let beveled = try corner(miterLimit: 7)
        XCTAssertEqual(beveled.name(165, 102), ".")
        XCTAssertEqual(beveled.name(180, 104), ".")
    }

    private func dashed(_ lengths: [CGFloat], phase: CGFloat = 0, cap: LoomLineCap = .butt, scale: CGFloat = 1) throws -> String {
        let image = try render { root in
            root.addSublayer(painted(CGRect(x: 0, y: 0, width: 200, height: 200)) { ctx in
                ctx.scaleBy(x: scale, y: 1)
                ctx.setStrokeColor(self.red)
                ctx.setLineWidth(4)
                ctx.setLineCap(cap)
                ctx.setLineDash(phase: phase, lengths: lengths)
                ctx.move(to: CGPoint(x: 20 / scale, y: 10))
                ctx.addLine(to: CGPoint(x: 120 / scale, y: 10))
                ctx.strokePath()
            })
        }
        var runs: [String] = []
        var start = -1
        for x in 0...200 {
            let on = x < 200 && image.name(x, 10) == "R"
            if on && start < 0 { start = x }
            if !on && start >= 0 {
                runs.append("\(start)-\(x - 1)")
                start = -1
            }
        }
        return runs.joined(separator: " ")
    }

    func testDashesMatchCoreGraphics() throws {
        XCTAssertEqual(try dashed([10, 5]), "20-29 35-44 50-59 65-74 80-89 95-104 110-119")
        XCTAssertEqual(try dashed([10, 5], phase: 3), "20-26 32-41 47-56 62-71 77-86 92-101 107-116")
        XCTAssertEqual(try dashed([10, 5], phase: -3), "23-32 38-47 53-62 68-77 83-92 98-107 113-119")
        XCTAssertEqual(try dashed([10]), "20-29 40-49 60-69 80-89 100-109")
        XCTAssertEqual(try dashed([10], phase: 10), "30-39 50-59 70-79 90-99 110-119")
        XCTAssertEqual(try dashed([10], phase: 25), "20-24 35-44 55-64 75-84 95-104 115-119")
        XCTAssertEqual(try dashed([10, 5, 3]), "20-29 35-37 48-52 56-65 71-73 84-88 92-101 107-109")
        XCTAssertEqual(try dashed([10, 5], cap: .round), "18-31 33-46 48-61 63-76 78-91 93-106 108-121")
        XCTAssertEqual(try dashed([10, 5], scale: 2), "20-39 50-69 80-99 110-119")
        XCTAssertEqual(try dashed([0, 0]), "20-119")
        XCTAssertEqual(try dashed([10, -5]), "20-119")
    }

    private func gradientImage(_ paint: @escaping (LoomGraphicsContext) -> Void) throws -> Image {
        try render { root in
            root.addSublayer(painted(CGRect(x: 0, y: 0, width: 100, height: 100), paint))
        }
    }

    private func textLine(_ text: String) -> TextLine {
        let length = Int32(text.utf16.count)
        let layout = try! Self.thread.graphics.createTextLayout(text)!
        try! layout.addSpan(0, length, "Segoe UI", 40, 400, false, 0, 0, 0)
        return try! layout.createLine(0, length)!
    }

    private func text(_ line: TextLine, at position: CGPoint, flipped: Bool = true, color: LoomCoreColor? = nil, _ setUp: @escaping (LoomGraphicsContext) -> Void = { _ in }) throws -> Image {
        try render { root in
            root.addSublayer(painted(CGRect(x: 0, y: 0, width: 200, height: 200)) { ctx in
                ctx.setFillColor(self.red)
                setUp(ctx)
                ctx.textMatrix = CGAffineTransform(a: 1, b: 0, c: 0, d: flipped ? -1 : 1, tx: 0, ty: 0)
                ctx.textPosition = position
                ctx.drawGlyphs(of: line, run: 0, start: 0, count: 0, color: color)
            })
        }
    }

    private func ink(_ image: Image) -> (x: ClosedRange<Int>, y: ClosedRange<Int>)? {
        var minX = 200, maxX = -1, minY = 200, maxY = -1
        for y in 0..<200 {
            for x in 0..<200 where image.red(x, y) > 60 || image.green(x, y) > 60 {
                minX = min(minX, x)
                maxX = max(maxX, x)
                minY = min(minY, y)
                maxY = max(maxY, y)
            }
        }
        return maxX < 0 ? nil : (minX...maxX, minY...maxY)
    }

    private func reach(_ image: Image, row y: Int) -> Int {
        (0..<200).filter { image.red($0, y) > 128 }.count
    }

    func testGlyphsStandOnTheBaselineWhenTheTextMatrixUndoesTheFlip() throws {
        let image = try text(textLine("L"), at: CGPoint(x: 20, y: 100))
        let box = try XCTUnwrap(ink(image))
        XCTAssertTrue((20...28).contains(box.x.lowerBound), "\(box)")
        XCTAssertEqual(box.y.upperBound, 99, accuracy: 1, "\(box)")
        XCTAssertEqual(box.y.lowerBound, 72, accuracy: 2, "\(box)")
        XCTAssertGreaterThan(reach(image, row: box.y.upperBound - 1), 2 * reach(image, row: box.y.lowerBound + 4))
    }

    func testGlyphsHangUpsideDownWithoutTheTextMatrix() throws {
        let image = try text(textLine("L"), at: CGPoint(x: 20, y: 100), flipped: false)
        let box = try XCTUnwrap(ink(image))
        XCTAssertEqual(box.y.lowerBound, 100, accuracy: 1, "\(box)")
        XCTAssertEqual(box.y.upperBound, 127, accuracy: 2, "\(box)")
        XCTAssertGreaterThan(reach(image, row: box.y.lowerBound + 1), 2 * reach(image, row: box.y.upperBound - 4))
    }

    func testGlyphsFollowTheTransformAndTheTextMatrix() throws {
        let line = textLine("LL")
        let plain = try XCTUnwrap(ink(try text(line, at: CGPoint(x: 20, y: 100))))
        let scaled = try XCTUnwrap(ink(try text(line, at: CGPoint(x: 10, y: 50)) { ctx in ctx.scaleBy(x: 2, y: 2) }))
        XCTAssertEqual(scaled.y.upperBound, 99, accuracy: 1, "\(scaled)")
        XCTAssertEqual(Double(scaled.y.count), 2 * Double(plain.y.count), accuracy: 3, "\(plain) \(scaled)")
        XCTAssertEqual(Double(scaled.x.count), 2 * Double(plain.x.count), accuracy: 3, "\(plain) \(scaled)")
        let widened = try render { root in
            root.addSublayer(painted(CGRect(x: 0, y: 0, width: 200, height: 200)) { ctx in
                ctx.setFillColor(self.red)
                ctx.textMatrix = CGAffineTransform(a: 2, b: 0, c: 0, d: -1, tx: 20, ty: 100)
                ctx.drawGlyphs(of: line, run: 0, start: 0, count: 0, color: nil)
            })
        }
        let wide = try XCTUnwrap(ink(widened))
        XCTAssertEqual(Double(wide.x.count), 2 * Double(plain.x.count), accuracy: 3, "\(plain) \(wide)")
        XCTAssertEqual(wide.y, plain.y)
    }

    func testGlyphsTakeTheFillColourAndAlphaUnlessTheyHaveTheirOwn() throws {
        let line = textLine("L")
        let faded = try text(line, at: CGPoint(x: 20, y: 100)) { ctx in ctx.setAlpha(0.5) }
        let box = try XCTUnwrap(ink(faded))
        let stem = (box.x.lowerBound...box.x.upperBound).map { faded.red($0, 85) }.max() ?? 0
        XCTAssertEqual(stem, 128, accuracy: 3)
        let green = try text(line, at: CGPoint(x: 20, y: 100), color: self.green)
        XCTAssertNotNil(green.row(85, "G"))
        XCTAssertNil(green.row(85, "R"))
    }

    func testALineDrawsEachRunInItsInkOnOneBaseline() throws {
        let font = LoomDirectWriteFont.systemFont(ofSize: 40)
        let line = LoomTextLine(runs: [LoomTextRun(text: "L", style: LoomTextStyle(font: font, ink: .context)), LoomTextRun(text: "L", style: LoomTextStyle(font: font, ink: .color(green)))])
        let image = try render { root in
            root.addSublayer(painted(CGRect(x: 0, y: 0, width: 200, height: 200)) { ctx in
                ctx.setFillColor(self.red)
                ctx.textMatrix = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 0)
                ctx.textPosition = CGPoint(x: 20, y: 100)
                line.draw(in: ctx)
                line.draw(in: ctx)
            })
        }
        let red = try XCTUnwrap(image.row(97, "R")), green = try XCTUnwrap(image.row(97, "G"))
        XCTAssertLessThan(red.lowerBound, green.lowerBound)
        XCTAssertLessThan(red.upperBound, green.upperBound)
        XCTAssertEqual(image.column(red.lowerBound + 2, "R")?.upperBound ?? 0, 99, accuracy: 1)
        XCTAssertEqual(image.column(green.lowerBound + 2, "G")?.upperBound ?? 0, 99, accuracy: 1)
        XCTAssertEqual(Double(green.lowerBound - red.lowerBound), Double(line.width) / 2, accuracy: 1, "\(red) \(green) \(line.width)")
        XCTAssertEqual(image.name(red.lowerBound + Int(line.width.rounded()) + 1, 97), "R")
        XCTAssertEqual(image.name(green.lowerBound + Int(line.width.rounded()) + 1, 97), "G")
    }

    func testAClearRunDrawsNothingAndKeepsItsAdvance() throws {
        let font = LoomDirectWriteFont.systemFont(ofSize: 40)
        let line = LoomTextLine(runs: [LoomTextRun(text: "L", style: LoomTextStyle(font: font, ink: .color(.clear))), LoomTextRun(text: "L", style: LoomTextStyle(font: font, ink: .context))])
        let image = try render { root in
            root.addSublayer(painted(CGRect(x: 0, y: 0, width: 200, height: 200)) { ctx in
                ctx.setFillColor(self.red)
                ctx.textMatrix = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 0)
                ctx.textPosition = CGPoint(x: 20, y: 100)
                line.draw(in: ctx)
            })
        }
        let red = try XCTUnwrap(image.row(97, "R"))
        XCTAssertGreaterThan(Double(red.lowerBound), 20 + Double(line.width) / 2 - 1, "\(red) \(line.width)")
        XCTAssertLessThan(Double(red.upperBound), 20 + Double(line.width) + 1)
    }

    func testGlyphsAreClipped() throws {
        let line = textLine("L")
        let image = try text(line, at: CGPoint(x: 20, y: 100)) { ctx in
            ctx.clip(to: CGRect(x: 0, y: 0, width: 200, height: 90))
        }
        let box = try XCTUnwrap(ink(image))
        XCTAssertEqual(box.y.upperBound, 89, "\(box)")
    }

    private func assertPixel(_ image: Image, _ x: Int, _ y: Int, _ rgb: (Int, Int, Int), file: StaticString = #filePath, line: UInt = #line) {
        let shown = (image.red(x, y), image.green(x, y), image.blue(x, y))
        XCTAssertTrue(abs(shown.0 - rgb.0) <= 3 && abs(shown.1 - rgb.1) <= 3 && abs(shown.2 - rgb.2) <= 3, "(\(x), \(y)) is \(shown), not \(rgb)", file: file, line: line)
    }

    func testLinearGradientsMatchCoreGraphics() throws {
        let space = LoomColorSpace(name: LoomColorSpace.sRGB)!
        let redToBlue = LoomGradient(colorsSpace: space, colors: [red, blue], locations: [0, 1])!
        for (options, left, right) in [(LoomCGGradientDrawingOptions(), (0, 0, 0), (0, 0, 0)), (.drawsBeforeStartLocation, (255, 0, 0), (0, 0, 0)), (.drawsAfterEndLocation, (0, 0, 0), (0, 0, 255))] {
            let image = try gradientImage { ctx in
                ctx.drawLinearGradient(redToBlue, start: CGPoint(x: 20, y: 0), end: CGPoint(x: 80, y: 0), options: options)
            }
            assertPixel(image, 10, 50, left)
            assertPixel(image, 20, 50, (253, 0, 2))
            assertPixel(image, 50, 50, (125, 0, 129))
            assertPixel(image, 79, 50, (2, 0, 253))
            assertPixel(image, 90, 50, right)
        }
        let fading = LoomGradient(colorsSpace: space, colors: [red, LoomCoreColor(srgbRed: 0, green: 1, blue: 0, alpha: 0)], locations: [0, 1])!
        let faded = try gradientImage { ctx in
            ctx.drawLinearGradient(fading, start: .zero, end: CGPoint(x: 100, y: 0), options: [])
        }
        assertPixel(faded, 50, 50, (63, 64, 0))
        assertPixel(faded, 25, 50, (140, 49, 0))
        let stretched = try gradientImage { ctx in
            ctx.scaleBy(x: 2, y: 1)
            ctx.drawLinearGradient(redToBlue, start: .zero, end: CGPoint(x: 25, y: 25), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        assertPixel(stretched, 25, 25, (60, 0, 195))
        assertPixel(stretched, 40, 10, (96, 0, 158))
        assertPixel(stretched, 0, 50, (0, 0, 255))
        let inset = LoomGradient(colorsSpace: space, colors: [red, blue], locations: [0.25, 0.75])!
        let three = LoomGradient(colorsSpace: space, colors: [red, green, blue], locations: nil)!
        let placed = try gradientImage { ctx in
            ctx.drawLinearGradient(inset, start: .zero, end: CGPoint(x: 100, y: 0), options: [])
            ctx.clip(to: CGRect(x: 0, y: 80, width: 100, height: 20))
            ctx.drawLinearGradient(three, start: CGPoint(x: 0, y: 80), end: CGPoint(x: 100, y: 80), options: [])
        }
        assertPixel(placed, 10, 50, (255, 0, 0))
        assertPixel(placed, 50, 50, (125, 0, 130))
        assertPixel(placed, 90, 50, (0, 0, 255))
        assertPixel(placed, 50, 90, (0, 253, 2))
    }

    func testAStrokedPathClipsToTheStrokeAndClearZeroesWhateverTheAlpha() throws {
        let image = try gradientImage { ctx in
            ctx.saveGState()
            ctx.setLineWidth(10)
            ctx.addRect(CGRect(x: 20, y: 20, width: 60, height: 60))
            ctx.replacePathWithStrokedPath()
            XCTAssertEqual(ctx.boundingBoxOfPath, CGRect(x: 15, y: 15, width: 70, height: 70))
            ctx.clip()
            ctx.setFillColor(self.red)
            ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
            ctx.restoreGState()
            ctx.setFillColor(self.green)
            ctx.fill(CGRect(x: 0, y: 90, width: 100, height: 10))
            ctx.setBlendMode(.clear)
            ctx.setFillColor(LoomCoreColor(srgbRed: 0, green: 0, blue: 1, alpha: 0.5))
            ctx.fill(CGRect(x: 0, y: 90, width: 50, height: 10))
        }
        assertPixel(image, 20, 50, (255, 0, 0))
        assertPixel(image, 16, 50, (255, 0, 0))
        assertPixel(image, 50, 50, (0, 0, 0))
        assertPixel(image, 25, 95, (0, 0, 0))
        assertPixel(image, 75, 95, (0, 255, 0))
    }

    func testAClearLeavesTheContentsTransparent() throws {
        let image = try render { root in
            root.addSublayer(painted(CGRect(x: 0, y: 0, width: 200, height: 100)) { ctx in
                ctx.setFillColor(self.red)
                ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
                ctx.clear(CGRect(x: 10, y: 10, width: 20, height: 20))
                ctx.translateBy(x: 100, y: 50)
                ctx.rotate(by: .pi / 4)
                ctx.clear(CGRect(x: -20, y: -20, width: 40, height: 40))
            })
        }
        XCTAssertEqual(image.name(20, 20), ".")
        XCTAssertEqual(image.name(5, 20), "R")
        XCTAssertEqual(image.name(35, 20), "R")
        XCTAssertEqual(image.name(100, 50), ".")
        XCTAssertEqual(image.name(100, 25), ".")
        XCTAssertEqual(image.name(78, 28), "R")
    }

    func testAnEvenOddFillLeavesAHoleAndAWindingOneDoesNot() throws {
        let image = try render { root in
            root.addSublayer(painted(CGRect(x: 0, y: 0, width: 200, height: 100)) { ctx in
                ctx.setFillColor(self.red)
                ctx.addRect(CGRect(x: 0, y: 0, width: 80, height: 80))
                ctx.addRect(CGRect(x: 20, y: 20, width: 40, height: 40))
                ctx.fillPath(using: .evenOdd)
                ctx.addRect(CGRect(x: 100, y: 0, width: 80, height: 80))
                ctx.addRect(CGRect(x: 120, y: 20, width: 40, height: 40))
                ctx.fillPath(using: .winding)
            })
        }
        XCTAssertEqual(image.name(40, 40), ".")
        XCTAssertEqual(image.name(10, 40), "R")
        XCTAssertEqual(image.name(140, 40), "R")
    }

    private func layered(_ paint: @escaping (LoomGraphicsContext) -> Void) throws -> Image {
        try render { root in
            root.addSublayer(painted(CGRect(x: 0, y: 0, width: 100, height: 100), paint))
        }
    }

    func testATransparencyLayerCompositesOnceAtTheAlphaOutsideIt() throws {
        let image = try layered { ctx in
            ctx.setAlpha(0.5)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.setFillColor(self.red)
            ctx.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
            ctx.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
            ctx.endTransparencyLayer()
        }
        XCTAssertEqual(image.red(5, 5), 128, accuracy: 1)
    }

    func testCopyAndClearInsideALayerTouchOnlyTheLayer() throws {
        let image = try layered { ctx in
            ctx.setFillColor(self.red)
            ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.setBlendMode(.copy)
            ctx.setFillColor(LoomCoreColor(gray: 0, alpha: 0))
            ctx.fill(CGRect(x: 0, y: 0, width: 50, height: 50))
            ctx.setBlendMode(.normal)
            ctx.setFillColor(self.green)
            ctx.fill(CGRect(x: 50, y: 50, width: 50, height: 50))
            ctx.clear(CGRect(x: 50, y: 50, width: 20, height: 20))
            ctx.endTransparencyLayer()
            ctx.fill(CGRect(x: 0, y: 90, width: 10, height: 10))
        }
        XCTAssertEqual(image.name(25, 25), "R")
        XCTAssertEqual(image.name(60, 60), "R")
        XCTAssertEqual(image.name(80, 80), "G")
        XCTAssertEqual(image.name(5, 95), "R")
    }

    func testAClipOutsideALayerCutsIt() throws {
        let image = try layered { ctx in
            ctx.clip(to: CGRect(x: 0, y: 0, width: 10, height: 10))
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.setFillColor(self.red)
            ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
            ctx.endTransparencyLayer()
        }
        XCTAssertEqual(image.row(5, "R"), 0...9)
        XCTAssertNil(image.row(50, "R"))
    }

    func testAClipThatOutlivesItsLayerStillCutsUntilItsSaveIsRestored() throws {
        let image = try layered { ctx in
            ctx.saveGState()
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.clip(to: CGRect(x: 0, y: 0, width: 50, height: 10))
            ctx.saveGState()
            ctx.setFillColor(self.blue)
            ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
            ctx.endTransparencyLayer()
            ctx.setFillColor(self.red)
            ctx.fill(CGRect(x: 0, y: 20, width: 100, height: 10))
            ctx.fill(CGRect(x: 25, y: 0, width: 75, height: 10))
            ctx.restoreGState()
            ctx.setFillColor(self.green)
            ctx.fill(CGRect(x: 0, y: 40, width: 100, height: 10))
        }
        XCTAssertEqual(image.row(5, "B"), 0...24)
        XCTAssertEqual(image.row(5, "R"), 25...49)
        XCTAssertNil(image.row(25, "R"))
        XCTAssertEqual(image.row(45, "G"), 0...99)
    }

    func testARedrawReplacesTheContents() throws {
        var layer: Painted?
        var color = red
        let image = try render({ root in
            let made = painted(CGRect(x: 0, y: 0, width: 100, height: 100)) { ctx in
                ctx.setFillColor(color)
                ctx.fill(CGRect(x: 0, y: 0, width: 50, height: 50))
            }
            root.addSublayer(made)
            layer = made
        }, then: { _ in
            LoomTransaction.setDisableActions(true)
            color = self.green
            layer?.setNeedsDisplay()
        })
        assertSpan(image.row(25, "G"), 0...49)
        XCTAssertNil(image.row(25, "R"))
    }

    private func image(_ pixels: [[UInt8]], width: Int) throws -> LoomCoreImage {
        let height = pixels.count / width
        let provider = try XCTUnwrap(LoomDataProvider(data: Data(pixels.flatMap { $0 })))
        let space = try XCTUnwrap(LoomColorSpace(name: LoomColorSpace.sRGB))
        let info = LoomBitmapInfo(rawValue: LoomImageAlphaInfo.premultipliedLast.rawValue)
        return try XCTUnwrap(LoomCoreImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space, bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent))
    }

    private func shown(_ paint: @escaping (LoomGraphicsContext) -> Void) throws -> Image {
        try render { root in
            root.addSublayer(painted(CGRect(x: 20, y: 30, width: 100, height: 50), paint))
        }
    }

    func testAnImageStandsOnItsRectsTop() throws {
        let pixels = try image([[255, 0, 0, 255], [0, 255, 0, 255]], width: 1)
        let image = try shown { ctx in
            ctx.interpolationQuality = .none
            ctx.draw(pixels, in: CGRect(x: 10, y: 10, width: 40, height: 20))
        }
        assertSpan(image.row(45, "G"), 30...69)
        assertSpan(image.column(50, "G"), 40...49)
        assertSpan(image.column(50, "R"), 50...59)
    }

    func testAnImageMadeOfADrawingIsDrawnLikeItsPixels() throws {
        let image = try shown { ctx in
            let made = LoomGraphicsContext(width: 4, height: 4)
            made.setFillColor(self.red)
            made.fill(CGRect(x: 0, y: 2, width: 4, height: 2))
            made.setFillColor(self.green)
            made.fill(CGRect(x: 0, y: 0, width: 4, height: 2))
            made.fill(CGRect(x: 0, y: 0, width: 100, height: 2))
            ctx.draw(made.makeImage()!, in: CGRect(x: 10, y: 10, width: 40, height: 20))
        }
        assertSpan(image.row(45, "G"), 30...69)
        assertSpan(image.column(50, "G"), 40...49)
        assertSpan(image.column(50, "R"), 50...59)
    }

    func testAnImageDrawsAtTheContextsAlpha() throws {
        let pixels = try image([[255, 0, 0, 255]], width: 1)
        let image = try shown { ctx in
            ctx.setAlpha(0.5)
            ctx.draw(pixels, in: CGRect(x: 10, y: 10, width: 40, height: 20))
        }
        XCTAssertEqual(image.red(50, 50), 128, accuracy: 2)
    }

    func testAMaskLetsThroughItsOpaquePixels() throws {
        let pixels = try image([[0, 0, 0, 255], [0, 0, 0, 0]], width: 2)
        let image = try shown { ctx in
            ctx.saveGState()
            ctx.clip(to: CGRect(x: 10, y: 10, width: 40, height: 20), mask: pixels)
            ctx.setFillColor(self.red)
            ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 50))
            ctx.restoreGState()
            ctx.setFillColor(self.green)
            ctx.fill(CGRect(x: 80, y: 0, width: 20, height: 50))
        }
        assertSpan(image.column(35, "R"), 40...59)
        assertSpan(image.row(50, "R"), 30...49, within: 10)
        XCTAssertEqual(image.name(65, 50), ".")
        assertSpan(image.row(50, "G"), 100...119)
    }

    func testAMaskMadeOfADrawingLetsThroughWhatItPaints() throws {
        let image = try shown { ctx in
            let made = LoomGraphicsContext(width: 40, height: 20)
            made.setFillColor(self.blue)
            made.fill(CGRect(x: 0, y: 0, width: 20, height: 5))
            ctx.saveGState()
            ctx.clip(to: CGRect(x: 10, y: 10, width: 40, height: 20), mask: made.makeImage()!)
            ctx.setFillColor(self.red)
            ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 50))
            ctx.restoreGState()
        }
        assertSpan(image.row(42, "R"), 30...49)
        assertSpan(image.column(40, "R"), 40...44)
        XCTAssertNil(image.row(42, "B"))
    }

    func testAShadowFallsBelowItsFill() throws {
        let image = try shown { ctx in
            ctx.setShadow(offset: CGSize(width: 0, height: -20), blur: 0, color: self.green)
            ctx.setFillColor(self.red)
            ctx.fill(CGRect(x: 10, y: 5, width: 40, height: 10))
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ctx.fill(CGRect(x: 70, y: 5, width: 20, height: 10))
        }
        assertSpan(image.column(50, "R"), 35...44)
        assertSpan(image.column(50, "G"), 55...64)
        assertSpan(image.row(60, "G"), 30...69)
    }

    func testARadialGradientStopsAtItsCircles() throws {
        let gradient = try XCTUnwrap(LoomGradient(colorsSpace: nil, colors: [red, red], locations: [0, 1]))
        let image = try shown { ctx in
            ctx.drawRadialGradient(gradient, startCenter: CGPoint(x: 50, y: 25), startRadius: 10, endCenter: CGPoint(x: 50, y: 25), endRadius: 20, options: [])
        }
        assertSpan(image.row(55, "R"), 50...89, within: 1)
        assertSpan(image.column(70, "R"), 35...74, within: 1)
        XCTAssertEqual(image.name(70, 55), ".")
    }

    func testARadialGradientRunsBetweenItsCircles() throws {
        let gradient = try XCTUnwrap(LoomGradient(colorsSpace: nil, colors: [red, green], locations: [0, 1]))
        let image = try shown { ctx in
            ctx.scaleBy(x: 2, y: 1)
            ctx.drawRadialGradient(gradient, startCenter: CGPoint(x: 25, y: 25), startRadius: 5, endCenter: CGPoint(x: 25, y: 25), endRadius: 15, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        assertSpan(image.row(55, "R"), 58...81, within: 3)
        XCTAssertEqual(image.red(90, 55), 128, accuracy: 8)
        XCTAssertEqual(image.name(110, 55), "G")
    }
}
