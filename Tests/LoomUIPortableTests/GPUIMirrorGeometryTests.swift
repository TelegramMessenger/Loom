import Foundation
@testable import LoomUI
import XCTest

final class GPUIMirrorGeometryTests: XCTestCase {
    func testFlippingMovesMaskedCornersWithoutSwappingLeftAndRight() {
        let size = CGSize(width: 20, height: 8)
        for flipped in [true, false] {
            let radii = GPUIRadii(radius: 9, size: size, scale: 2, flipped: flipped,
                                  minY: (true, false), maxY: (false, true))
            let expected = flipped ? GPUIRadii(topLeft: 8, bottomRight: 8) : GPUIRadii(topRight: 8, bottomLeft: 8)
            XCTAssertEqual(radii, expected)
        }
    }

    func testContinuousCornersAdjustOnlyWhenTheStraightPartDisappears() {
        func corners(width: CGFloat, height: CGFloat, all: Bool = true) -> GPUIRadii {
            GPUIRadii(radius: 4, size: CGSize(width: width, height: height), scale: 2, flipped: true,
                      minY: (true, true), maxY: (all, true), continuousExpansion: 1.25)
        }
        XCTAssertEqual(corners(width: 9.5, height: 9.5).topLeft, 7.6, accuracy: 0.0001)
        XCTAssertEqual(corners(width: 9.5, height: 9.5, all: false).topLeft, 8)
        XCTAssertEqual(corners(width: 9.5, height: 10).topLeft, 8)
        XCTAssertEqual(corners(width: 11, height: 11).topLeft, 8)
        XCTAssertTrue(corners(width: 10, height: 10).continuous)
    }

    func testNoCornersMeansNoCurveBytes() {
        let radii = GPUIRadii(radius: 4, size: CGSize(width: 10, height: 10), scale: 2, flipped: true,
                              minY: (false, false), maxY: (false, false), continuousExpansion: 1.25)
        XCTAssertEqual(radii, .zero)
        XCTAssertEqual(radii.curveBytes, 0)
    }
}
