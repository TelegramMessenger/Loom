@testable import LoomDesktop
import XCTest

final class ClipTests: XCTestCase {
    func testANestedRoundedClipKeepsTheCornersItSharesWithTheOuterOne() {
        var canvas = Canvas()
        canvas.clip = (CGRect(x: 0, y: 0, width: 200, height: 100), Radii(20))
        var expected = Radii(4)
        expected.tl = 20
        expected.bl = 20
        canvas.clipping(CGRect(x: 0, y: 0, width: 100, height: 100), Radii(4)) { inner in
            XCTAssertEqual(inner.clip?.radii, expected)
        }
    }

    func testANestedRoundedClipStaysSquareWhereTheOuterOneCutsIt() {
        var canvas = Canvas(), top = Radii()
        top.tl = 20
        top.tr = 20
        canvas.clip = (CGRect(x: 0, y: 0, width: 200, height: 100), top)
        canvas.clipping(CGRect(x: 0, y: 0, width: 200, height: 300), Radii(12)) { inner in
            XCTAssertEqual(inner.clip?.rect, CGRect(x: 0, y: 0, width: 200, height: 100))
            XCTAssertEqual(inner.clip?.radii, top)
        }
    }

    func testARoundedClipCutsAChildOnlyWhereItReachesACorner() {
        var canvas = Canvas()
        canvas.clip = (CGRect(x: 0, y: 0, width: 200, height: 100), Radii(12))
        let inset = CGRect(x: 16, y: -20, width: 168, height: 40)
        XCTAssertEqual(canvas.rounded(inset, Radii(8)).0, inset)
        XCTAssertEqual(canvas.rounded(inset, Radii(8)).1, Radii(8))
        let row = CGRect(x: 0, y: -20, width: 200, height: 40)
        var top = Radii()
        top.tl = 12
        top.tr = 12
        XCTAssertEqual(canvas.rounded(row, Radii()).0, CGRect(x: 0, y: 0, width: 200, height: 20))
        XCTAssertEqual(canvas.rounded(row, Radii()).1, top)
    }
}
