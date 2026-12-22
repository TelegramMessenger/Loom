import LoomGeometry
import XCTest

final class AffineInverseScaleTests: XCTestCase {
    func testRoundTripWithLargeAndSmallDeterminants() {
        let point = LoomPoint(x: 3, y: -4)
        for scale in [CGFloat.greatestFiniteMagnitude.squareRoot() * 2, CGFloat.leastNormalMagnitude] {
            let transform = LoomTransform(a: scale, b: scale, c: -scale, d: scale, tx: scale, ty: -scale)
            let result = point.applying(transform).applying(transform.inverted())
            XCTAssertEqual(result.x, point.x, accuracy: 1e-6)
            XCTAssertEqual(result.y, point.y, accuracy: 1e-6)
        }
    }

    func testSingularMatrixStillReturnsItself() {
        let singular = LoomTransform(a: 2, b: 4, c: 1, d: 2, tx: 5, ty: 6)
        XCTAssertEqual(singular.inverted(), singular)
    }
}
