import Foundation
@testable import LoomUI
import XCTest

final class GPUIRasterSizeTests: XCTestCase {
    func testReadbackScalesPointsBeforeRoundingOutward() throws {
        let points = CGSize(width: 12.25, height: 5.75)
        let standard = try XCTUnwrap(GPUIRasterSize(readback: points, scale: 0.5))
        XCTAssertEqual(standard.width, 13)
        XCTAssertEqual(standard.height, 6)
        let retina = try XCTUnwrap(GPUIRasterSize(readback: points, scale: 2))
        XCTAssertEqual(retina.width, 25)
        XCTAssertEqual(retina.height, 12)
        XCTAssertEqual(retina.fit, 1)
    }

    func testTheSideLimitRoundsDownAndKeepsThinImagesVisible() throws {
        let raster = try XCTUnwrap(GPUIRasterSize(readback: CGSize(width: 8192, height: 3.75), scale: 2))
        XCTAssertEqual(raster.fit, 0.5)
        XCTAssertEqual(raster.width, 8192)
        XCTAssertEqual(raster.height, 3)
        let image = GPUIRasterSize(width: 1, height: 16_384)
        XCTAssertEqual(image.width, 1)
        XCTAssertEqual(image.height, 8192)
        XCTAssertEqual(image.fit, 0.5)
    }

    func testAreaLimitAppliesToBothReadbackAndConversion() throws {
        let exact = GPUIRasterSize(width: 8192, height: 4096)
        XCTAssertEqual(exact.fit, 1)
        XCTAssertEqual(exact.width * exact.height, GPUIRasterSize.maximumPixels)
        let raster = try XCTUnwrap(GPUIRasterSize(readback: CGSize(width: 8192, height: 8192)))
        let image = GPUIRasterSize(width: 8192, height: 8192)
        for size in [raster, image] {
            XCTAssertEqual(size.width, 5792)
            XCTAssertEqual(size.height, 5792)
            XCTAssertEqual(size.fit, CGFloat(0.5).squareRoot())
        }
    }

    func testInvalidReadbackDimensionsAreRejectedBeforeIntegerConversion() {
        for side: CGFloat in [0, -1, .nan, .infinity] {
            XCTAssertNil(GPUIRasterSize(readback: CGSize(width: 10, height: side)))
            XCTAssertNil(GPUIRasterSize(readback: CGSize(width: side, height: 10)))
        }
        XCTAssertNil(GPUIRasterSize(readback: CGSize(width: 10, height: 10), scale: .infinity))
    }
}
