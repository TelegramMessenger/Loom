import XCTest
import LoomCore
@testable import LoomUI

final class CaptureNodePolicyTests: XCTestCase {
    func testClassifyPrefersSkipThenShapeThenGradientThenPlain() {
        XCTAssertNil(LoomCaptureNodePolicy.classify(isSkippedLayer: true, isShapeLayer: true, isGradientLayer: true))
        XCTAssertEqual(LoomCaptureNodePolicy.classify(isSkippedLayer: false, isShapeLayer: true, isGradientLayer: true), .shape)
        XCTAssertEqual(LoomCaptureNodePolicy.classify(isSkippedLayer: false, isShapeLayer: false, isGradientLayer: true), .gradient)
        XCTAssertEqual(LoomCaptureNodePolicy.classify(isSkippedLayer: false, isShapeLayer: false, isGradientLayer: false), .plain)
    }

    func testShouldCopyRawContents() {
        XCTAssertTrue(LoomCaptureNodePolicy.shouldCopyRawContents(isCGImage: true, isIOSurface: false))
        XCTAssertTrue(LoomCaptureNodePolicy.shouldCopyRawContents(isCGImage: false, isIOSurface: true))
        XCTAssertFalse(LoomCaptureNodePolicy.shouldCopyRawContents(isCGImage: false, isIOSurface: false))
    }
}
