import LoomCoreAnimation
import XCTest

final class AnimationTimelineOwnershipTests: XCTestCase {
    private let linear = LoomAnimationTiming(kind: .timing("linear"), duration: 1, delay: 0)

    func testALayerDroppedWithoutRemoveIsFreedAndItsPlaceIsUsedAgain() {
        let timeline = LoomAnimationTimeline()
        weak var first: LoomAnimationLayer?
        do {
            let layer = timeline.makeLayer()
            first = layer
            XCTAssertTrue(layer.isAttached)
        }
        XCTAssertNil(first)
        for _ in 0 ..< 100 { _ = timeline.makeLayer() }
        XCTAssertEqual(timeline.placesMade, 1)
    }

    func testALayerWithARunningAnimationLivesUntilItEnds() {
        let timeline = LoomAnimationTimeline()
        var finished: [Bool] = []
        weak var kept: LoomAnimationLayer?
        do {
            let layer = timeline.makeLayer()
            kept = layer
            timeline.commit(at: 0) { $0.set(layer, .positionX, to: 10, timing: linear) { finished.append($0) } }
        }
        XCTAssertNotNil(kept)
        timeline.advance(to: 0.5)
        XCTAssertNotNil(kept)
        XCTAssertEqual(kept?.presentation.positionX, 5)
        timeline.advance(to: 2)
        XCTAssertEqual(finished, [true])
        XCTAssertNil(kept)
        _ = timeline.makeLayer()
        XCTAssertEqual(timeline.placesMade, 1)
    }

    func testTheTimelineMayGoBeforeItsLayers() {
        var timeline: LoomAnimationTimeline? = LoomAnimationTimeline()
        var layer = timeline?.makeLayer()
        timeline?.commit(at: 0) { $0.set(layer!, .opacity, to: 0.5) }
        timeline = nil
        XCTAssertEqual(layer?.model.opacity, 0.5)
        XCTAssertEqual(layer?.isAttached, false)
        layer = nil
        XCTAssertNil(layer)
    }

    func testCompletionsOfOneFrameRunInTheOrderTheirChangesWereMade() {
        let timeline = LoomAnimationTimeline()
        let layers = (0 ..< 3).map { _ in timeline.makeLayer() }
        var order: [Int] = []
        timeline.commit(at: 0) { transaction in
            for (index, layer) in layers.enumerated() {
                transaction.set(layer, .positionX, to: 10, timing: linear) { _ in order.append(index) }
            }
        }
        timeline.advance(to: 2)
        XCTAssertEqual(order, [0, 1, 2])
    }
}
