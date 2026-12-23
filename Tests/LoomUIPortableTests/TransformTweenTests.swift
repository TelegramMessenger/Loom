import Foundation
import LoomCore
import LoomGeometry
@testable import LoomUI
import XCTest

final class TransformTweenTests: XCTestCase {
    private let start = LoomTransform3D.identity.translatedBy(x: 10, y: 20, z: 0)
    private let target = LoomTransform3D.identity.translatedBy(x: 30, y: -20, z: 0).scaledBy(x: 2, y: 4, z: 1)

    func testAWholeMatrixMovesFromTheStartToTheTarget() {
        let tween = LoomTransformTween(from: start, to: target, start: 5, curve: .timed(.named("linear"), duration: 2, delay: 0))
        XCTAssertEqual(tween.value(at: 5), start)
        let middle = tween.value(at: 6)
        XCTAssertEqual(middle.m11, 1.5, accuracy: 1e-6)
        XCTAssertEqual(middle.m22, 2.5, accuracy: 1e-6)
        XCTAssertEqual(middle.m41, 20, accuracy: 1e-6)
        XCTAssertEqual(middle.m42, 0, accuracy: 1e-6)
        XCTAssertFalse(tween.hasEnded(at: 6.9))
        XCTAssertTrue(tween.hasEnded(at: 7))
        XCTAssertEqual(tween.value(at: 7), target)
    }

    func testADelayHoldsTheStart() {
        let tween = LoomTransformTween(from: start, to: target, start: 0, curve: .timed(.named("linear"), duration: 1, delay: 3))
        XCTAssertEqual(tween.value(at: 2.9), start)
        XCTAssertFalse(tween.hasEnded(at: 3.5))
        XCTAssertTrue(tween.hasEnded(at: 4))
    }
}
