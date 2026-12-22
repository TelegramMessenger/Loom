import LoomGeometry
import XCTest

final class RotationAxisScaleTests: XCTestCase {
    func testUniformAxisScalingPreservesRotation() {
        let reference = LoomTransform3D(rotationAngle: .pi / 3, x: 1, y: -2, z: 2)
        for scale in [CGFloat.greatestFiniteMagnitude / 4, CGFloat.leastNormalMagnitude] {
            let rotated = LoomTransform3D(rotationAngle: .pi / 3, x: scale, y: -2 * scale, z: 2 * scale)
            XCTAssertEqual(rotated.m11, reference.m11, accuracy: 1e-6)
            XCTAssertEqual(rotated.m12, reference.m12, accuracy: 1e-6)
            XCTAssertEqual(rotated.m31, reference.m31, accuracy: 1e-6)
        }
    }

    func testInvalidAxesStillProduceIdentity() {
        for x in [CGFloat.zero, .infinity, .nan] {
            XCTAssertTrue(LoomTransform3D(rotationAngle: 1, x: x, y: 0, z: 0).isIdentity)
        }
    }
}
