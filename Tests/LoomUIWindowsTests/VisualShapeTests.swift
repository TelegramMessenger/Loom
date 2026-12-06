import Foundation
import XCTest
import LoomGeometry
@testable import LoomUICore
@testable import LoomUIWindows

final class VisualShapeTests: PixelTestCase {
    private func shape(_ frame: CGRect, _ configure: (LoomCoreShapeLayer) -> Void) -> LoomCoreShapeLayer {
        let shape = LoomCoreShapeLayer()
        shape.frame = frame
        configure(shape)
        return shape
    }

    private func rect(_ r: CGRect) -> LoomPath {
        let path = LoomMutablePath()
        path.addRect(r)
        return path
    }

    private func line(_ points: [CGPoint]) -> LoomPath {
        let path = LoomMutablePath()
        path.move(to: points[0])
        for point in points.dropFirst() { path.addLine(to: point) }
        return path
    }

    private func stroked(_ path: LoomPath, width: CGFloat, _ configure: (LoomCoreShapeLayer) -> Void = { _ in }) throws -> Image {
        try render { root in
            root.addSublayer(shape(CGRect(x: 0, y: 0, width: 200, height: 200)) {
                $0.path = path
                $0.fillColor = nil
                $0.strokeColor = self.blue
                $0.lineWidth = width
                configure($0)
            })
        }
    }

    func testAPathFillsInTheLayersSpaceAndPastItsBounds() throws {
        let image = try render { root in
            root.addSublayer(shape(CGRect(x: 20, y: 20, width: 100, height: 100)) {
                $0.path = self.rect(CGRect(x: 10, y: 10, width: 60, height: 40))
                $0.fillColor = self.red
            })
            root.addSublayer(shape(CGRect(x: 150, y: 150, width: 0, height: 0)) {
                $0.path = self.rect(CGRect(x: -10, y: 0, width: 40, height: 30))
                $0.fillColor = self.green
            })
        }
        assertSpan(image.row(50, "R"), 30...89)
        assertSpan(image.column(50, "R"), 30...69)
        assertSpan(image.row(160, "G"), 140...179)
    }

    func testTheStrokeIsCentredOnThePathAndDrawnOverTheFill() throws {
        let image = try render { root in
            root.addSublayer(shape(CGRect(x: 20, y: 20, width: 100, height: 100)) {
                $0.path = self.rect(CGRect(x: 10, y: 10, width: 60, height: 60))
                $0.fillColor = self.red
                $0.strokeColor = self.blue
                $0.lineWidth = 10
            })
        }
        XCTAssertEqual(image.name(27, 60), "B")
        XCTAssertEqual(image.name(33, 60), "B")
        XCTAssertEqual(image.name(37, 60), "R")
        XCTAssertEqual(image.name(23, 60), ".")
        XCTAssertEqual(image.name(92, 60), "B")
    }

    func testStrokeEndTrimsTheStrokeOnly() throws {
        let image = try render { root in
            root.addSublayer(shape(CGRect(x: 0, y: 0, width: 200, height: 200)) {
                $0.path = self.line([CGPoint(x: 20, y: 50), CGPoint(x: 120, y: 50)])
                $0.fillColor = nil
                $0.strokeColor = self.blue
                $0.lineWidth = 6
                $0.strokeEnd = 0.5
            })
            root.addSublayer(shape(CGRect(x: 0, y: 0, width: 200, height: 200)) {
                $0.path = self.rect(CGRect(x: 20, y: 100, width: 100, height: 40))
                $0.fillColor = self.red
                $0.strokeStart = 0.5
            })
        }
        assertSpan(image.row(50, "B"), 20...69)
        assertSpan(image.row(120, "R"), 20...119)
    }

    func testCapsExtendTheEnds() throws {
        let path = line([CGPoint(x: 40, y: 50), CGPoint(x: 140, y: 50)])
        assertSpan(try stroked(path, width: 10).row(50, "B"), 40...139)
        assertSpan(try stroked(path, width: 10) { $0.lineCap = .square }.row(50, "B"), 35...144)
        let round = try stroked(path, width: 10) { $0.lineCap = .round }
        assertSpan(round.row(50, "B"), 35...144)
        XCTAssertEqual(round.name(35, 45), ".")
        XCTAssertEqual(try stroked(path, width: 10) { $0.lineCap = .square }.name(35, 45), "B")
    }

    func testTheMiterLimitIsCoreGraphicsRatioOfMiterToWidth() throws {
        let vee = line([CGPoint(x: 70, y: 160), CGPoint(x: 100, y: 100), CGPoint(x: 130, y: 160)])
        let mitred = try stroked(vee, width: 10) { $0.miterLimit = 2.5 }
        let top = try XCTUnwrap(mitred.column(100, "B")).lowerBound
        XCTAssertLessThanOrEqual(top, 91)
        let bevelled = try stroked(vee, width: 10) { $0.miterLimit = 2 }
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(bevelled.column(100, "B")).lowerBound, 96)
        let round = try stroked(vee, width: 10) { $0.lineJoin = .round }
        let roundTop = try XCTUnwrap(round.column(100, "B")).lowerBound
        XCTAssertTrue((94...96).contains(roundTop), "\(roundTop)")
    }

    func testDashesAreInPointsFromThePhase() throws {
        let path = line([CGPoint(x: 0, y: 50), CGPoint(x: 200, y: 50)])
        let dashed = try stroked(path, width: 4) { $0.lineDashPattern = [10, 10] }
        XCTAssertEqual(dashed.name(5, 50), "B")
        XCTAssertEqual(dashed.name(15, 50), ".")
        XCTAssertEqual(dashed.name(25, 50), "B")
        XCTAssertEqual(dashed.name(35, 50), ".")
        let shifted = try stroked(path, width: 4) {
            $0.lineDashPattern = [10, 10]
            $0.lineDashPhase = 5
        }
        XCTAssertEqual(shifted.name(2, 50), "B")
        XCTAssertEqual(shifted.name(8, 50), ".")
        XCTAssertEqual(shifted.name(17, 50), "B")
    }

    func testTheFillRule() throws {
        let rings: LoomPath = {
            let path = LoomMutablePath()
            path.addRect(CGRect(x: 20, y: 20, width: 80, height: 80))
            path.addRect(CGRect(x: 40, y: 40, width: 40, height: 40))
            return path
        }()
        let winding = try render { root in
            root.addSublayer(shape(CGRect(x: 0, y: 0, width: 200, height: 200)) { $0.path = rings; $0.fillColor = self.red })
        }
        XCTAssertEqual(winding.name(60, 60), "R")
        let evenOdd = try render { root in
            root.addSublayer(shape(CGRect(x: 0, y: 0, width: 200, height: 200)) {
                $0.path = rings
                $0.fillColor = self.red
                $0.fillRule = .evenOdd
            })
        }
        XCTAssertEqual(evenOdd.name(60, 60), ".")
        XCTAssertEqual(evenOdd.name(30, 60), "R")
    }

    func testTheShapeSitsAboveTheBackgroundAndBelowTheSublayers() throws {
        let image = try render({ root in
            let layer = shape(CGRect(x: 20, y: 20, width: 100, height: 100)) { _ in }
            layer.backgroundColor = green
            layer.addSublayer(self.layer(CGRect(x: 0, y: 0, width: 30, height: 30), blue))
            root.addSublayer(layer)
        }, then: { root in
            LoomTransaction.setDisableActions(true)
            let layer = root.sublayers![0] as! LoomCoreShapeLayer
            layer.path = self.rect(CGRect(x: 10, y: 10, width: 60, height: 60))
            layer.fillColor = self.red
        })
        XCTAssertEqual(image.name(25, 25), "B")
        XCTAssertEqual(image.name(60, 60), "R")
        XCTAssertEqual(image.name(110, 110), "G")
    }

    func testColoursCanChangeAndGoAway() throws {
        let image = try render({ root in
            root.addSublayer(shape(CGRect(x: 0, y: 0, width: 200, height: 200)) {
                $0.path = self.rect(CGRect(x: 20, y: 20, width: 60, height: 60))
                $0.fillColor = self.red
                $0.strokeColor = self.blue
                $0.lineWidth = 10
            })
            root.addSublayer(shape(CGRect(x: 0, y: 0, width: 200, height: 200)) {
                $0.path = self.rect(CGRect(x: 120, y: 20, width: 60, height: 60))
                $0.fillColor = self.red
                $0.strokeColor = self.blue
                $0.lineWidth = 10
            })
        }, then: { root in
            LoomTransaction.setDisableActions(true)
            let first = root.sublayers![0] as! LoomCoreShapeLayer
            first.fillColor = self.green
            first.strokeColor = nil
            let second = root.sublayers![1] as! LoomCoreShapeLayer
            second.fillColor = nil
            second.strokeColor = self.green
        })
        XCTAssertEqual(image.name(50, 50), "G")
        XCTAssertEqual(image.name(22, 50), "G")
        XCTAssertEqual(image.name(17, 50), ".")
        XCTAssertEqual(image.name(150, 50), ".")
        XCTAssertEqual(image.name(120, 50), "G")
    }

    func testAPathCanChangeAndBeCleared() throws {
        let moved = try render({ root in
            root.addSublayer(shape(CGRect(x: 0, y: 0, width: 200, height: 200)) {
                $0.path = self.rect(CGRect(x: 10, y: 10, width: 20, height: 20))
                $0.fillColor = self.red
            })
        }, then: { root in
            LoomTransaction.setDisableActions(true)
            (root.sublayers![0] as! LoomCoreShapeLayer).path = self.rect(CGRect(x: 100, y: 100, width: 40, height: 40))
        })
        XCTAssertEqual(moved.name(20, 20), ".")
        assertSpan(moved.row(120, "R"), 100...139)
        let cleared = try render({ root in
            root.addSublayer(shape(CGRect(x: 0, y: 0, width: 200, height: 200)) {
                $0.path = self.rect(CGRect(x: 10, y: 10, width: 20, height: 20))
                $0.fillColor = self.red
            })
        }, then: { root in
            LoomTransaction.setDisableActions(true)
            (root.sublayers![0] as! LoomCoreShapeLayer).path = nil
        })
        XCTAssertNil(cleared.row(20, "R"))
    }
}
