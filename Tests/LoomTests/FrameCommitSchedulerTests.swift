import Foundation
import LoomCoreAnimation
import XCTest

final class FrameCommitSchedulerTests: XCTestCase {
    func testNestedBatchingAndDrainScheduling() {
        var scheduler = LoomFrameCommitScheduler()
        XCTAssertFalse(scheduler.defers)
        XCTAssertFalse(scheduler.hasPending)
        XCTAssertFalse(scheduler.enqueueDelivery {})
        XCTAssertFalse(scheduler.deferWork {})

        scheduler.beginFrames()
        scheduler.beginFrames()
        XCTAssertTrue(scheduler.defers)
        XCTAssertTrue(scheduler.enqueueDelivery(refreshingShaders: true) {})
        XCTAssertTrue(scheduler.hasPending)

        let inner = scheduler.endFrames()
        XCTAssertFalse(inner.releaseRetired)
        XCTAssertFalse(inner.shouldScheduleDrain)
        XCTAssertTrue(inner.timedWork.isEmpty)

        let outer = scheduler.endFrames()
        XCTAssertTrue(outer.releaseRetired)
        XCTAssertTrue(outer.shouldScheduleDrain)
        XCTAssertFalse(scheduler.defers)
        XCTAssertTrue(scheduler.enqueueDelivery {})
        XCTAssertTrue(scheduler.finishScheduledDrain())

        let batch = scheduler.takeDeliveries()
        XCTAssertEqual(batch.deliveries.count, 2)
        XCTAssertTrue(batch.refreshesShaders)
        XCTAssertFalse(scheduler.hasPending)
        XCTAssertFalse(scheduler.enqueueDelivery {})

        let empty = scheduler.takeDeliveries()
        XCTAssertTrue(empty.deliveries.isEmpty)
        XCTAssertFalse(empty.refreshesShaders)
    }

    func testStagedIntraDrainHandoff() {
        var scheduler = LoomFrameCommitScheduler()
        var order: [String] = []

        scheduler.beginFrames()
        XCTAssertTrue(scheduler.scheduleInNextFrame(now: 1) {
            order.append("due")
            XCTAssertTrue(scheduler.deferWork {
                order.append("frame")
                XCTAssertTrue(scheduler.enqueueHostWork(isMainThread: true) {
                    order.append("host")
                    XCTAssertTrue(scheduler.enqueueDelivery(refreshingShaders: true) {
                        order.append("delivery")
                    })
                })
            })
        })

        for work in scheduler.takeDueWork(now: 1) { work() }
        for work in scheduler.takeFrameWork() { work() }
        for work in scheduler.takeHostWork() { work() }
        let batch = scheduler.takeDeliveries()
        XCTAssertTrue(batch.refreshesShaders)
        for action in batch.deliveries { action() }

        XCTAssertEqual(order, ["due", "frame", "host", "delivery"])
        XCTAssertFalse(scheduler.hasPending)
    }

    func testHostWorkQueueingAndNestedFrameDecisions() {
        var scheduler = LoomFrameCommitScheduler()
        XCTAssertFalse(scheduler.queuesHostWork(isMainThread: true))
        XCTAssertFalse(scheduler.enqueueHostWork(isMainThread: true) {})

        scheduler.beginFrames()
        XCTAssertFalse(scheduler.queuesHostWork(isMainThread: false))
        XCTAssertTrue(scheduler.queuesHostWork(isMainThread: true))
        XCTAssertTrue(scheduler.enqueueHostWork(isMainThread: true) {})

        XCTAssertEqual(scheduler.enterFrame(bracket: false, drains: true), .topLevel(shouldBracket: true))
        XCTAssertTrue(scheduler.queuesHostWork(isMainThread: true))
        XCTAssertEqual(scheduler.enterFrame(bracket: true, drains: true), .nested)
        scheduler.exitFrame()
        scheduler.exitFrame()

        _ = scheduler.takeHostWork()
        XCTAssertFalse(scheduler.hasPending)
        XCTAssertEqual(scheduler.enterFrame(bracket: false, drains: true), .topLevel(shouldBracket: false))
        scheduler.exitFrame()
    }

    func testTimedWorkOrderingAndAnimationRejection() {
        var scheduler = LoomFrameCommitScheduler()
        XCTAssertFalse(scheduler.scheduleInNextFrame(now: 1) {})
        XCTAssertFalse(scheduler.scheduleAfterAnimations(now: 1, tracks: []) {})

        scheduler.beginFrames()
        var order: [String] = []
        XCTAssertFalse(scheduler.scheduleAfterAnimations(
            now: 10,
            tracks: [LoomAnimationTimingTrack(repeatCount: 1, repeatDuration: 0, autoreverses: false, speed: 1, startTime: 10, duration: 0.5)]
        ) { order.append("bad-repeat") })
        XCTAssertFalse(scheduler.scheduleAfterAnimations(
            now: 10,
            tracks: [LoomAnimationTimingTrack(repeatCount: 0, repeatDuration: 2, autoreverses: false, speed: 1, startTime: 10, duration: 0.5)]
        ) { order.append("bad-repeat-duration") })
        XCTAssertFalse(scheduler.scheduleAfterAnimations(
            now: 10,
            tracks: [LoomAnimationTimingTrack(repeatCount: 0, repeatDuration: 0, autoreverses: true, speed: 1, startTime: 10, duration: 0.5)]
        ) { order.append("bad-autoreverse") })
        XCTAssertFalse(scheduler.scheduleAfterAnimations(
            now: 10,
            tracks: [LoomAnimationTimingTrack(repeatCount: 0, repeatDuration: 0, autoreverses: false, speed: 0, startTime: 10, duration: 0.5)]
        ) { order.append("bad-speed") })

        XCTAssertTrue(scheduler.scheduleAfterAnimations(
            now: 10,
            tracks: [
                LoomAnimationTimingTrack(repeatCount: 0, repeatDuration: 0, autoreverses: false, speed: 2, startTime: 10, duration: 1.0),
                LoomAnimationTimingTrack(repeatCount: 0, repeatDuration: 0, autoreverses: false, speed: 1, startTime: nil, duration: 0.25),
            ]
        ) { order.append("after") })
        XCTAssertTrue(scheduler.scheduleInNextFrame(now: 10.1) { order.append("next") })
        XCTAssertEqual(scheduler.pendingTimedCount, 2)

        for work in scheduler.takeDueWork(now: 10.2) { work() }
        XCTAssertEqual(order, ["next"])
        XCTAssertEqual(scheduler.pendingTimedCount, 1)

        let ended = scheduler.endFrames()
        XCTAssertEqual(ended.timedWork.count, 1)
        XCTAssertEqual(ended.timedWork[0].due, 10.5, accuracy: 1e-9)
        ended.timedWork[0].work()
        XCTAssertEqual(order, ["next", "after"])
    }

    func testTickBracketingLatch() {
        var scheduler = LoomFrameCommitScheduler()
        XCTAssertFalse(scheduler.shouldBracketTick(active: false))
        scheduler.finishTick()

        XCTAssertTrue(scheduler.shouldBracketTick(active: true))
        _ = scheduler.enterFrame(bracket: true, drains: true)
        scheduler.exitFrame()
        scheduler.finishTick()

        scheduler.beginFrames()
        XCTAssertTrue(scheduler.enqueueDelivery {})
        XCTAssertTrue(scheduler.shouldBracketTick(active: false))
        _ = scheduler.enterFrame(bracket: true, drains: true)
        scheduler.exitFrame()
        scheduler.finishTick()

        XCTAssertTrue(scheduler.shouldBracketTick(active: false))
        scheduler.finishTick()
    }
}
