import XCTest
import LoomCore
@testable import LoomUI

final class LazyTextFindSupportTests: XCTestCase {
    func testSupportsKindHandlesScrollMediaAndUnsupportedKinds() {
        XCTAssertTrue(LoomLazyTextFindSupport.supportsKind(.list, isPager: false, width: nil, height: nil))
        XCTAssertTrue(LoomLazyTextFindSupport.supportsKind(.hlist, isPager: true, width: nil, height: nil))
        XCTAssertTrue(LoomLazyTextFindSupport.supportsKind(.hscroll, isPager: false, width: nil, height: nil))
        XCTAssertFalse(LoomLazyTextFindSupport.supportsKind(.hscroll, isPager: true, width: nil, height: nil))
        XCTAssertTrue(LoomLazyTextFindSupport.supportsKind(.image, isPager: false, width: 120, height: 80))
        XCTAssertFalse(LoomLazyTextFindSupport.supportsKind(.image, isPager: false, width: nil, height: 80))
        XCTAssertFalse(LoomLazyTextFindSupport.supportsKind(.media, isPager: false, width: .infinity, height: 80))
        XCTAssertFalse(LoomLazyTextFindSupport.supportsKind(.media, isPager: false, width: 40, height: .nan))
        XCTAssertFalse(LoomLazyTextFindSupport.supportsKind(.scroll, isPager: false, width: nil, height: nil))
        XCTAssertFalse(LoomLazyTextFindSupport.supportsKind(.toggle, isPager: false, width: nil, height: nil))
    }

    func testSupportsStyleRequiresAllFlagsClean() {
        XCTAssertTrue(LoomLazyTextFindSupport.supportsStyle(
            secretTextEmpty: true,
            counterEmpty: true,
            rollIsNull: true,
            hasNonShapeEffects: false,
            hasKeyframes: false,
            aboveNatives: false,
            belowNatives: false
        ))
        XCTAssertFalse(LoomLazyTextFindSupport.supportsStyle(
            secretTextEmpty: false,
            counterEmpty: true,
            rollIsNull: true,
            hasNonShapeEffects: false,
            hasKeyframes: false,
            aboveNatives: false,
            belowNatives: false
        ))
        XCTAssertFalse(LoomLazyTextFindSupport.supportsStyle(
            secretTextEmpty: true,
            counterEmpty: true,
            rollIsNull: true,
            hasNonShapeEffects: true,
            hasKeyframes: false,
            aboveNatives: false,
            belowNatives: false
        ))
        XCTAssertFalse(LoomLazyTextFindSupport.supportsStyle(
            secretTextEmpty: true,
            counterEmpty: true,
            rollIsNull: true,
            hasNonShapeEffects: false,
            hasKeyframes: true,
            aboveNatives: false,
            belowNatives: false
        ))
    }
}
