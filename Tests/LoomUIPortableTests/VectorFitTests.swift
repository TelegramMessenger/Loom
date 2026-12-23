import Foundation
import LoomCore
import LoomGeometry
import XCTest

final class VectorFitTests: XCTestCase {
    private func placed(align: UInt8, slice: Bool = false, in size: CGSize) -> CGRect {
        var content = VectorContent()
        content.viewBox = [10, 20, 40, 20]
        content.align = align
        content.slice = slice
        return CGRect(x: 10, y: 20, width: 40, height: 20).applying(content.fit(size))
    }

    func testADrawingIsShownWholeAtEachOfTheNinePlaces() {
        for align in 1...9 {
            let column = CGFloat((align - 1) % 3), row = CGFloat((align - 1) / 3)
            XCTAssertEqual(placed(align: UInt8(align), in: CGSize(width: 100, height: 100)), CGRect(x: 0, y: 25 * row, width: 100, height: 50), "\(align)")
            XCTAssertEqual(placed(align: UInt8(align), in: CGSize(width: 100, height: 20)), CGRect(x: 30 * column, y: 0, width: 40, height: 20), "\(align)")
        }
    }

    func testASlicedDrawingFillsItsFrameAndHangsOver() {
        for align in 1...9 {
            let column = CGFloat((align - 1) % 3), row = CGFloat((align - 1) / 3)
            XCTAssertEqual(placed(align: UInt8(align), slice: true, in: CGSize(width: 100, height: 100)), CGRect(x: -50 * column, y: 0, width: 200, height: 100), "\(align)")
            XCTAssertEqual(placed(align: UInt8(align), slice: true, in: CGSize(width: 100, height: 20)), CGRect(x: 0, y: -15 * row, width: 100, height: 50), "\(align)")
        }
    }

    func testADrawingWithoutAnAspectRatioIsStretched() {
        for slice in [false, true] {
            XCTAssertEqual(placed(align: 0, slice: slice, in: CGSize(width: 100, height: 10)), CGRect(x: 0, y: 0, width: 100, height: 10))
        }
    }
}
