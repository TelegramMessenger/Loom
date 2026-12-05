import Foundation
import XCTest
@testable import LoomUICore

final class PagingTests: XCTestCase {
    private typealias Phase = ScrollGestureVelocityModel.Phase

    private func input(_ phase: Phase, dx: CGFloat = 0, dy: CGFloat = 0, momentum: Phase = [], at timestamp: TimeInterval) -> LoomPaging.Input {
        LoomPaging.Input(phase: phase, momentumPhase: momentum, deltaX: dx, deltaY: dy, timestamp: timestamp)
    }

    func testAHorizontalSwipeBeginsTracksAndReleasesWithItsVelocity() {
        var paging = LoomPaging()
        var steps: [String] = []
        let events = [
            input(.mayBegin, at: 0),
            input(.began, dx: -10, dy: 2, at: 1.0 / 64),
            input(.changed, dx: -10, at: 2.0 / 64),
            input(.changed, dx: -10, at: 3.0 / 64),
            input(.ended, at: 4.0 / 64),
        ]
        for event in events {
            let (consumed, step) = paging.handle(event, fingerDelta: { -event.deltaX }, canBegin: { _ in true })
            switch step {
            case .none: steps.append("none \(consumed)")
            case .begin(let delta): steps.append("begin \(delta)")
            case .track(let delta): steps.append("track \(delta)")
            case .cancel: steps.append("cancel")
            case .release(let velocity): steps.append("release \(velocity)")
            }
        }
        XCTAssertEqual(steps, ["none false", "begin 10.0", "track 10.0", "track 10.0", "release 640.0"])
        XCTAssertFalse(paging.isPaging)
        let momentum = paging.handle(input([], dx: -5, momentum: .changed, at: 5.0 / 64), fingerDelta: { 5 }, canBegin: { _ in true })
        XCTAssertTrue(momentum.consumed, "the momentum that follows a page swipe is swallowed")
    }

    func testAVerticalSwipeNeverPagesAndAsksForTheFingerDeltaOnlyToDecide() {
        var paging = LoomPaging()
        var asked = 0
        for event in [input(.began, dx: 1, dy: -8, at: 0), input(.changed, dx: 9, dy: -1, at: 0.01), input(.ended, at: 0.02)] {
            let (consumed, _) = paging.handle(event, fingerDelta: { asked += 1; return 0 }, canBegin: { _ in true })
            XCTAssertFalse(consumed)
        }
        XCTAssertEqual(asked, 1)
        XCTAssertFalse(paging.handle(input([], dy: -5, momentum: .changed, at: 0.03), fingerDelta: { 0 }, canBegin: { _ in true }).consumed)
    }

    func testTheTargetPageFollowsVelocityThenDistance() {
        XCTAssertEqual(LoomPaging.target(selected: 1, offset: -20, width: 300, velocity: -400), 2)
        XCTAssertEqual(LoomPaging.target(selected: 1, offset: -20, width: 300, velocity: 400), 1)
        XCTAssertEqual(LoomPaging.target(selected: 1, offset: -120, width: 300, velocity: 0), 2)
        XCTAssertEqual(LoomPaging.target(selected: 1, offset: -90, width: 300, velocity: 0), 1)
        XCTAssertEqual(LoomPaging.offset(-250, adding: -100, selected: 1, count: 3, width: 300), -300)
        XCTAssertEqual(LoomPaging.offset(10, adding: 20, selected: 0, count: 3, width: 300), 0)
    }
}
