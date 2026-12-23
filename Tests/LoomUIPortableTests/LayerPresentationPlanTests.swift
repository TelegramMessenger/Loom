import Foundation
@testable import LoomUI
import XCTest

final class LayerPresentationPlanTests: XCTestCase {
    private func timing(
        speed: Double = 1,
        beginTime: Double = 10,
        timeOffset: Double = 0,
        duration: Double = 2,
        autoreverses: Bool = false,
        repeatDuration: Double = 0,
        repeatCount: Double = 1,
        fillsBackwards: Bool = false,
        fillsForwards: Bool = false,
        removedOnCompletion: Bool = true
    ) -> LayerPresentationPlan.Timing {
        .init(
            speed: speed,
            beginTime: beginTime,
            timeOffset: timeOffset,
            duration: duration,
            autoreverses: autoreverses,
            repeatDuration: repeatDuration,
            repeatCount: repeatCount,
            fillsBackwards: fillsBackwards,
            fillsForwards: fillsForwards,
            removedOnCompletion: removedOnCompletion
        )
    }

    func testActiveTimeHandlesFillModesAutoreverseAndRepeats() {
        XCTAssertNil(LayerPresentationPlan.activeTime(timing(beginTime: 10, duration: 0), parentTime: 11, inGroup: false, inherited: 0))

        let inherited = LayerPresentationPlan.activeTime(timing(beginTime: 10, duration: 0), parentTime: 10.5, inGroup: true, inherited: 2)
        XCTAssertEqual(inherited, .init(time: 0.5, duration: 2))

        XCTAssertNil(LayerPresentationPlan.activeTime(timing(beginTime: 10), parentTime: 9, inGroup: false, inherited: 0))
        let backFilled = LayerPresentationPlan.activeTime(timing(beginTime: 10, fillsBackwards: true), parentTime: 9, inGroup: false, inherited: 0)
        XCTAssertEqual(backFilled, .init(time: 0, duration: 2))

        XCTAssertNil(LayerPresentationPlan.activeTime(timing(beginTime: 10), parentTime: 13, inGroup: false, inherited: 0))
        let forwardHeld = LayerPresentationPlan.activeTime(timing(beginTime: 10, fillsForwards: true, removedOnCompletion: false), parentTime: 13, inGroup: false, inherited: 0)
        XCTAssertEqual(forwardHeld, .init(time: 2, duration: 2))

        let reversed = LayerPresentationPlan.activeTime(timing(beginTime: 10, duration: 2, autoreverses: true), parentTime: 13.5, inGroup: false, inherited: 0)
        XCTAssertEqual(reversed, .init(time: 0.5, duration: 2))

        let reversedEnd = LayerPresentationPlan.activeTime(timing(beginTime: 10, duration: 2, autoreverses: true, fillsForwards: true, removedOnCompletion: false), parentTime: 20, inGroup: false, inherited: 0)
        XCTAssertEqual(reversedEnd, .init(time: 0, duration: 2))

        let repeatByDuration = LayerPresentationPlan.activeTime(timing(beginTime: 0, duration: 2, repeatDuration: 5), parentTime: 4.5, inGroup: true, inherited: 0)
        XCTAssertEqual(repeatByDuration, .init(time: 0.5, duration: 2))

        let unstartedRoot = LayerPresentationPlan.activeTime(timing(beginTime: 0, timeOffset: 0.75, duration: 2), parentTime: 50, inGroup: false, inherited: 0)
        XCTAssertEqual(unstartedRoot, .init(time: 0.75, duration: 2))
    }

    func testKeyframeSegmentInterpolationDiscreteAndBounds() {
        XCTAssertNil(LayerPresentationPlan.keyframeSegment(valueCount: 0, keyTimes: nil, progress: 0.5, discrete: false))
        XCTAssertNil(LayerPresentationPlan.keyframeSegment(valueCount: 2, keyTimes: [0], progress: 0.5, discrete: false))

        let single = LayerPresentationPlan.keyframeSegment(valueCount: 1, keyTimes: nil, progress: 0.5, discrete: false)
        XCTAssertEqual(single, .init(index: 0, nextIndex: 0, progress: 0))

        let mid = LayerPresentationPlan.keyframeSegment(valueCount: 3, keyTimes: nil, progress: 0.75, discrete: false)
        XCTAssertEqual(mid, .init(index: 1, nextIndex: 2, progress: 0.5))

        let discrete = LayerPresentationPlan.keyframeSegment(valueCount: 3, keyTimes: [0, 0.2, 1], progress: 0.5, discrete: true)
        XCTAssertEqual(discrete, .init(index: 1, nextIndex: 2, progress: 0))

        let clampedEnd = LayerPresentationPlan.keyframeSegment(valueCount: 3, keyTimes: nil, progress: 1.2, discrete: false)
        XCTAssertEqual(clampedEnd, .init(index: 2, nextIndex: 2, progress: 0))
    }

    func testBlendCoversScalarPointRectAndAdditiveModes() {
        let model = LayerPresentationPlan.Geometry(position: CGPoint(x: 10, y: 20), bounds: CGRect(x: 0, y: 0, width: 100, height: 50))
        var g = model
        LayerPresentationPlan.blend(from: .point(CGPoint(x: 20, y: 40)), to: .point(CGPoint(x: 60, y: 80)), progress: 0.5, path: "position", additive: false, model: model, into: &g)
        XCTAssertEqual(g.position, CGPoint(x: 40, y: 60))

        LayerPresentationPlan.blend(from: .scalar(10), to: .scalar(30), progress: 0.5, path: "position.x", additive: true, model: model, into: &g)
        XCTAssertEqual(g.position.x, 60)

        LayerPresentationPlan.blend(from: .rect(CGRect(x: 0, y: 0, width: 100, height: 50)), to: .rect(CGRect(x: 20, y: 10, width: 140, height: 90)), progress: 0.5, path: "bounds", additive: false, model: model, into: &g)
        XCTAssertEqual(g.bounds, CGRect(x: 10, y: 5, width: 120, height: 70))

        LayerPresentationPlan.blend(from: nil, to: .scalar(10), progress: 0.5, path: "bounds.size.width", additive: true, model: model, into: &g)
        XCTAssertEqual(g.bounds.width, 125)

        LayerPresentationPlan.blend(from: .point(CGPoint(x: 4, y: 8)), to: nil, progress: 0.5, path: "bounds.origin", additive: true, model: model, into: &g)
        XCTAssertEqual(g.bounds.origin, CGPoint(x: 12, y: 9))
    }

    func testLocalPresentedFrameAndAncestorDeltas() {
        let modelPos = CGPoint(x: 50, y: 50)
        let modelBounds = CGRect(x: 0, y: 0, width: 100, height: 40)
        let presented = LayerPresentationPlan.Geometry(position: CGPoint(x: 60, y: 55), bounds: CGRect(x: 10, y: 20, width: 120, height: 60))
        let frame = LayerPresentationPlan.localPresentedFrame(frame: CGRect(x: 0, y: 30, width: 100, height: 40), modelPosition: modelPos, modelBounds: modelBounds, anchorPoint: CGPoint(x: 0.5, y: 0.5), presented: presented)
        XCTAssertEqual(frame, CGRect(x: 0, y: 25, width: 120, height: 60))

        let deltas = LayerPresentationPlan.ancestorDeltas(modelPosition: modelPos, modelBounds: modelBounds, presented: presented)
        XCTAssertEqual(deltas.moved, CGPoint(x: 10, y: 5))
        XCTAssertEqual(deltas.scrolled, CGPoint(x: -10, y: -20))
    }
}
