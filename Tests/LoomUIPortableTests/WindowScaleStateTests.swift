import Foundation
@testable import LoomGeometry
import XCTest

final class WindowScaleStateTests: XCTestCase {
    private func scaled(_ percent: Int, backing: CGFloat = 2) -> LoomWindowScaleState {
        var state = LoomWindowScaleState(backing: backing)
        _ = state.begin(LoomInterfaceScale(percent: percent, backing: backing))
        state.end()
        return state
    }

    func testAChangeStartsOnceAndReturnsTheOldScale() {
        var state = LoomWindowScaleState(backing: 2)
        let next = LoomInterfaceScale(percent: 150, backing: 2)
        XCTAssertEqual(state.begin(next), LoomInterfaceScale(percent: 100, backing: 2))
        XCTAssertEqual(state.metrics, next)
        XCTAssertFalse(state.followsResize)
        XCTAssertNil(state.begin(LoomInterfaceScale(percent: 200, backing: 2)))
        XCTAssertEqual(state.metrics, next)
        state.end()
        XCTAssertTrue(state.followsResize)
        XCTAssertFalse(scaled(100).followsResize)
    }

    func testTheMinimumIsSetOnlyWhenItChanges() {
        var state = LoomWindowScaleState(backing: 1)
        let frame = CGSize(width: 800, height: 600), most = CGSize(width: 5000, height: 5000), screen = CGSize(width: 1440, height: 900)
        XCTAssertNil(state.takeMinimum(frame: frame, maximum: most, available: screen))
        state.setMinimum(CGSize(width: 400, height: 300))
        XCTAssertEqual(state.takeMinimum(frame: frame, maximum: most, available: screen), CGSize(width: 400, height: 300))
        XCTAssertNil(state.takeMinimum(frame: frame, maximum: most, available: screen))
        XCTAssertEqual(state.takeMinimum(frame: CGSize(width: 350, height: 600), maximum: most, available: screen), CGSize(width: 350, height: 300))
        XCTAssertEqual(state.takeMinimum(frame: frame, maximum: most, available: screen), CGSize(width: 400, height: 300))
    }

    func testAResizeMeasuresFromTheLastViewport() {
        var state = scaled(200)
        XCTAssertEqual(state.resize(root: CGSize(width: 800, height: 600), bounds: CGSize(width: 800, height: 600), autoresizesSubviews: true, from: CGSize(width: 800, height: 600)),
                       .init(bounds: CGSize(width: 400, height: 300), subviewsFrom: CGSize(width: 1200, height: 900)))
        XCTAssertEqual(state.resize(root: CGSize(width: 1000, height: 600), bounds: CGSize(width: 500, height: 300), autoresizesSubviews: true),
                       .init(bounds: nil, subviewsFrom: CGSize(width: 900, height: 600)))
        XCTAssertEqual(state.resize(root: CGSize(width: 1000, height: 600), bounds: CGSize(width: 500, height: 300), autoresizesSubviews: true), .init(bounds: nil, subviewsFrom: nil))
        XCTAssertEqual(state.resize(root: CGSize(width: 600, height: 600), bounds: CGSize(width: 500, height: 300), autoresizesSubviews: false),
                       .init(bounds: CGSize(width: 300, height: 300), subviewsFrom: nil))
    }

    func testAnotherPassIsNeededWhenLayoutResizesTheRoot() {
        var state = scaled(200)
        _ = state.resize(root: CGSize(width: 800, height: 600), bounds: .zero, autoresizesSubviews: true)
        XCTAssertFalse(state.needsAnotherPass(root: CGSize(width: 800, height: 600)))
        XCTAssertTrue(state.needsAnotherPass(root: CGSize(width: 820, height: 600)))
        XCTAssertFalse(scaled(100).needsAnotherPass(root: CGSize(width: 820, height: 600)))
    }
}
