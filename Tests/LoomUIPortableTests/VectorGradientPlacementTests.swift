import Foundation
import LoomCore
import LoomGeometry
@testable import LoomUI
import XCTest

final class VectorGradientPlacementTests: XCTestCase {
    private func gradient(_ coords: [Float], radial: Bool = false, userSpace: Bool = true, transform: Int32 = -1) -> VectorGradient {
        var g = VectorGradient()
        g.radial = radial
        g.userSpace = userSpace
        g.transform = transform
        g.coords = coords
        return g
    }

    private func shown(_ point: CGPoint, _ place: VectorGradientPlacement) -> CGPoint {
        CGPoint(x: point.x * place.bounds.width, y: point.y * place.bounds.height).applying(place.transform)
    }

    private func check(_ a: CGPoint, _ x: CGFloat, _ y: CGFloat, _ message: String = "", line: UInt = #line) {
        XCTAssertEqual(a.x, x, accuracy: 1e-9, message, line: line)
        XCTAssertEqual(a.y, y, accuracy: 1e-9, message, line: line)
    }

    func testTheGradientFillsASquareAroundThePaintedArea() throws {
        let extent = CGRect(x: 0, y: 0, width: 10, height: 4)
        let place = try XCTUnwrap(VectorGradientPlacement(gradient([0, 0, 10, 0]), in: VectorContent(), box: extent, extent: extent, transform: .identity))
        XCTAssertEqual(place.bounds, CGRect(x: 0, y: 0, width: 12, height: 12))
        XCTAssertEqual(place.transform, CGAffineTransform(translationX: -1, y: -4))
        check(place.start, 1.0 / 12, 4.0 / 12)
        check(place.end, 11.0 / 12, 4.0 / 12)
    }

    func testALargerDrawingGetsALargerLayerInsteadOfAStretchedOne() throws {
        let extent = CGRect(x: 0, y: 0, width: 20, height: 8)
        let place = try XCTUnwrap(VectorGradientPlacement(gradient([0, 0, 10, 0]), in: VectorContent(), box: .zero, extent: extent, transform: CGAffineTransform(scaleX: 2, y: 2)))
        XCTAssertEqual(place.bounds, CGRect(x: 0, y: 0, width: 22, height: 22))
        XCTAssertEqual(place.transform, CGAffineTransform(translationX: -1, y: -7))
        check(shown(place.start, place), 0, 0)
        check(shown(place.end, place), 20, 0)
    }

    func testBoundingBoxUnitsStretchTheGradientOverTheShape() throws {
        let box = CGRect(x: 10, y: 20, width: 40, height: 10)
        let place = try XCTUnwrap(VectorGradientPlacement(gradient([0, 0, 1, 0], userSpace: false), in: VectorContent(), box: box, extent: box, transform: .identity))
        XCTAssertEqual(place.bounds.width, 24, accuracy: 1e-9)
        XCTAssertEqual(place.bounds.height, 24, accuracy: 1e-9)
        XCTAssertEqual(place.transform.a, 2, accuracy: 1e-9)
        XCTAssertEqual(place.transform.d, 0.5, accuracy: 1e-9)
        check(shown(place.start, place), 10, 20)
        check(shown(place.end, place), 50, 20)
    }

    func testTheTransformOfTheGradientComesBeforeItsUnitsAndTheDrawing() throws {
        var content = VectorContent()
        content.transforms = [1, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0.5, 0.25]
        let box = CGRect(x: 0, y: 0, width: 10, height: 10), whole = CGRect(x: 0, y: 0, width: 20, height: 20)
        let place = try XCTUnwrap(VectorGradientPlacement(gradient([0, 0, 0, 1], userSpace: false, transform: 1), in: content, box: box, extent: whole, transform: CGAffineTransform(scaleX: 2, y: 2)))
        check(shown(place.start, place), 10, 5)
        check(shown(place.end, place), 10, 25)
    }

    func testARoundGradientRunsFromItsCenterToTheCornerOfItsRadius() throws {
        let extent = CGRect(x: 0, y: 0, width: 10, height: 10)
        let place = try XCTUnwrap(VectorGradientPlacement(gradient([5, 4, 3, 5, 4, 0], radial: true), in: VectorContent(), box: extent, extent: extent, transform: .identity))
        check(shown(place.start, place), 5, 4)
        check(shown(place.end, place), 8, 7)
    }

    func testTurnedMirroredAndSkewedDrawingsAreCoveredCompletely() throws {
        let extent = CGRect(x: 3, y: -8, width: 30, height: 6)
        let transforms = [CGAffineTransform(rotationAngle: 0.7), CGAffineTransform(scaleX: 1, y: -1), CGAffineTransform(a: 1.5, b: 0.25, c: -0.5, d: 0.75, tx: 4, ty: -9)]
        for t in transforms {
            let place = try XCTUnwrap(VectorGradientPlacement(gradient([1, 2, 7, 5]), in: VectorContent(), box: .zero, extent: extent, transform: t))
            let inner = extent.insetBy(dx: -0.99, dy: -0.99), back = place.transform.inverted()
            for corner in [CGPoint(x: inner.minX, y: inner.minY), CGPoint(x: inner.maxX, y: inner.minY), CGPoint(x: inner.minX, y: inner.maxY), CGPoint(x: inner.maxX, y: inner.maxY)] {
                XCTAssertTrue(place.bounds.contains(corner.applying(back)), "\(t) leaves out \(corner)")
            }
            let start = CGPoint(x: 1, y: 2).applying(t), end = CGPoint(x: 7, y: 5).applying(t)
            check(shown(place.start, place), start.x, start.y)
            check(shown(place.end, place), end.x, end.y)
            XCTAssertEqual(abs(place.transform.a * place.transform.d - place.transform.b * place.transform.c), 1, accuracy: 1e-9)
        }
    }

    func testNothingIsPaintedWithoutAnArea() {
        let line = CGRect(x: 0, y: 0, width: 10, height: 0), column = CGRect(x: 0, y: 0, width: 0, height: 10), area = CGRect(x: 0, y: 0, width: 10, height: 10)
        func place(userSpace: Bool = true, box: CGRect, extent: CGRect, _ t: CGAffineTransform = .identity) -> VectorGradientPlacement? {
            VectorGradientPlacement(gradient([0, 0, 1, 0], userSpace: userSpace), in: VectorContent(), box: box, extent: extent, transform: t)
        }
        XCTAssertNil(place(userSpace: false, box: line, extent: area))
        XCTAssertNil(place(userSpace: false, box: column, extent: area))
        XCTAssertNotNil(place(box: line, extent: line), "a line has an area once it is painted")
        XCTAssertNil(place(box: area, extent: area, CGAffineTransform(scaleX: 1e-7, y: 1e-6)))
        XCTAssertNotNil(place(box: area, extent: area, CGAffineTransform(scaleX: 1e-5, y: 1e-6)))
        XCTAssertNil(place(box: area, extent: .null))
        XCTAssertNil(place(box: area, extent: CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 1)))
        XCTAssertNil(place(box: area, extent: CGRect(x: 0, y: 0, width: 1, height: CGFloat.infinity)))
    }
}
