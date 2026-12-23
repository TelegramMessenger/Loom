import Foundation
import LoomUI
import XCTest

final class BlurPolicyTests: XCTestCase {
    func testUnchangedShortCircuitsBeforeEvaluatingRemoveCondition() {
        var evaluatedRemove = false
        let action = LoomBlurPolicy.updateAction(
            isUnchanged: true,
            hasCurve: false,
            shouldRemoveBlur: {
                evaluatedRemove = true
                return true
            }()
        )
        XCTAssertEqual(action, .skip)
        XCTAssertFalse(evaluatedRemove)
    }

    func testAnimatedCurveSelectsAnimateWithoutEvaluatingRemoveCondition() {
        var evaluatedRemove = false
        let action = LoomBlurPolicy.updateAction(
            isUnchanged: false,
            hasCurve: true,
            shouldRemoveBlur: {
                evaluatedRemove = true
                return true
            }()
        )
        XCTAssertEqual(action, .animate)
        XCTAssertFalse(evaluatedRemove)
    }

    func testStaticPathRoutesBetweenRemoveAndSetStatic() {
        XCTAssertEqual(
            LoomBlurPolicy.updateAction(isUnchanged: false, hasCurve: false, shouldRemoveBlur: true),
            .remove
        )
        XCTAssertEqual(
            LoomBlurPolicy.updateAction(isUnchanged: false, hasCurve: false, shouldRemoveBlur: false),
            .setStatic
        )
    }
}
