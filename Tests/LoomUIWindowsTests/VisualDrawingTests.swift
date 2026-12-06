import Foundation
import XCTest
import LoomGeometry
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
}
