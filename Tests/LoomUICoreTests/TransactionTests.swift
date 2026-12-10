import Foundation
import XCTest
@testable import LoomUICore
#if canImport(QuartzCore)
import QuartzCore
#endif

private final class Recorder: LoomTransactionParticipant {
    var commits: [Double] = []

    func transactionDidCommit(at time: Double) {
        commits.append(time)
    }
}

private final class Seen: @unchecked Sendable {
    var duration = 0.0
}

final class TransactionTests: XCTestCase {
    private var queue: [() -> Void] = []
    private var savedSchedule: ((@escaping () -> Void) -> Void)?
    private var savedNow: (() -> Double)?

    override func setUp() {
        super.setUp()
        savedSchedule = LoomTransaction.schedule
        savedNow = LoomTransaction.now
        LoomTransaction.schedule = { [unowned self] work in queue.append(work) }
        LoomTransaction.now = { 42 }
    }

    override func tearDown() {
        drain()
        LoomTransaction.schedule = savedSchedule!
        LoomTransaction.now = savedNow!
        super.tearDown()
    }

    private func drain() {
        while !queue.isEmpty {
            let work = queue
            queue = []
            for item in work { item() }
        }
    }

    func testValuesNestAndUnwind() {
        XCTAssertEqual(LoomTransaction.animationDuration(), 0.25)
        XCTAssertFalse(LoomTransaction.disableActions())
        XCTAssertNil(LoomTransaction.animationTimingFunction())
        LoomTransaction.begin()
        LoomTransaction.setAnimationDuration(1.5)
        LoomTransaction.setDisableActions(true)
        LoomTransaction.setAnimationTimingFunction(LoomMediaTimingFunction(name: .easeIn))
        LoomTransaction.begin()
        XCTAssertEqual(LoomTransaction.animationDuration(), 1.5)
        XCTAssertTrue(LoomTransaction.disableActions())
        XCTAssertEqual(LoomTransaction.animationTimingFunction(), LoomMediaTimingFunction(name: .easeIn))
        LoomTransaction.setAnimationDuration(3)
        LoomTransaction.setDisableActions(false)
        XCTAssertFalse(LoomTransaction.disableActions())
        LoomTransaction.commit()
        XCTAssertEqual(LoomTransaction.animationDuration(), 1.5)
        XCTAssertTrue(LoomTransaction.disableActions())
        LoomTransaction.commit()
        XCTAssertEqual(LoomTransaction.animationDuration(), 0.25)
        XCTAssertFalse(LoomTransaction.disableActions())
        LoomTransaction.commit()
        XCTAssertEqual(LoomTransaction.animationDuration(), 0.25)
    }

    func testCompletionWaitsForAnimationsStartedAfterItIncludingNestedOnes() {
        var fired: [String] = []
        LoomTransaction.begin()
        LoomTransaction.setCompletionBlock { fired.append("outer") }
        LoomTransaction.begin()
        LoomTransaction.setCompletionBlock { fired.append("inner") }
        let long = LoomTransaction.animationStarted()
        LoomTransaction.commit()
        let short = LoomTransaction.animationStarted()
        LoomTransaction.commit()
        drain()
        XCTAssertEqual(fired, [])
        LoomTransaction.animationStopped(short)
        XCTAssertEqual(fired, [])
        LoomTransaction.animationStopped(long)
        XCTAssertEqual(fired, ["inner", "outer"])
    }

    func testEachCompletionBlockTakesTheAnimationsStartedWhileItWasSet() {
        var fired: [String] = []
        LoomTransaction.begin()
        LoomTransaction.setCompletionBlock { fired.append("first") }
        let first = LoomTransaction.animationStarted()
        LoomTransaction.setCompletionBlock { fired.append("second") }
        let second = LoomTransaction.animationStarted()
        LoomTransaction.commit()
        LoomTransaction.animationStopped(first)
        XCTAssertEqual(fired, ["first"])
        LoomTransaction.animationStopped(second)
        XCTAssertEqual(fired, ["first", "second"])
    }

    func testCompletionWithNothingToWaitForFiresOnTheNextTurn() {
        var fired: [String] = []
        LoomTransaction.begin()
        let outer = LoomTransaction.animationStarted()
        LoomTransaction.setCompletionBlock { fired.append("late") }
        LoomTransaction.begin()
        LoomTransaction.setCompletionBlock { fired.append("inner") }
        LoomTransaction.commit()
        XCTAssertEqual(fired, [])
        LoomTransaction.commit()
        XCTAssertEqual(fired, [])
        drain()
        XCTAssertEqual(fired, ["inner", "late"])
        LoomTransaction.animationStopped(outer)
        XCTAssertEqual(fired, ["inner", "late"])
    }

    func testAStoppedAnimationDoesNotFireAnOpenTransaction() {
        var fired = 0
        LoomTransaction.begin()
        LoomTransaction.setCompletionBlock { fired += 1 }
        let started = LoomTransaction.animationStarted()
        LoomTransaction.animationStopped(started)
        XCTAssertEqual(fired, 0)
        LoomTransaction.commit()
        XCTAssertEqual(fired, 0)
        drain()
        XCTAssertEqual(fired, 1)
    }

    func testChangesOutsideATransactionCommitOnTheNextTurn() {
        let recorder = Recorder()
        LoomTransaction.participate(recorder)
        LoomTransaction.setDisableActions(true)
        LoomTransaction.begin()
        XCTAssertTrue(LoomTransaction.disableActions())
        LoomTransaction.commit()
        XCTAssertEqual(recorder.commits, [])
        XCTAssertTrue(LoomTransaction.disableActions())
        drain()
        XCTAssertEqual(recorder.commits, [42])
        XCTAssertFalse(LoomTransaction.disableActions())
        LoomTransaction.participate(recorder)
        LoomTransaction.flush()
        XCTAssertEqual(recorder.commits, [42, 42])
        drain()
        XCTAssertEqual(recorder.commits, [42, 42])
    }

    func testAnExplicitTransactionDeliversOnItsOutermostCommit() {
        let recorder = Recorder()
        LoomTransaction.begin()
        LoomTransaction.begin()
        LoomTransaction.participate(recorder)
        LoomTransaction.commit()
        XCTAssertEqual(recorder.commits, [])
        LoomTransaction.commit()
        XCTAssertEqual(recorder.commits, [42])
        LoomTransaction.participate(recorder)
        LoomTransaction.begin()
        LoomTransaction.flush()
        XCTAssertEqual(recorder.commits, [42])
        LoomTransaction.commit()
        drain()
        XCTAssertEqual(recorder.commits, [42, 42])
    }

    func testOtherThreadsKeepTheirOwnStack() {
        LoomTransaction.begin()
        LoomTransaction.setAnimationDuration(2)
        let seen = Seen()
        let finished = DispatchSemaphore(value: 0)
        let thread = Thread {
            seen.duration = LoomTransaction.animationDuration()
            LoomTransaction.begin()
            LoomTransaction.setAnimationDuration(7)
            LoomTransaction.commit()
            finished.signal()
        }
        thread.start()
        finished.wait()
        XCTAssertEqual(seen.duration, 0.25)
        XCTAssertEqual(LoomTransaction.animationDuration(), 2)
        LoomTransaction.commit()
    }

    #if canImport(QuartzCore)
    func testCoreAnimationNestsTheSameWay() {
        XCTAssertEqual(CATransaction.animationDuration(), 0.25)
        CATransaction.begin()
        CATransaction.setAnimationDuration(1.5)
        CATransaction.setDisableActions(true)
        CATransaction.begin()
        XCTAssertEqual(CATransaction.animationDuration(), 1.5)
        XCTAssertTrue(CATransaction.disableActions())
        CATransaction.setAnimationDuration(3)
        CATransaction.setDisableActions(false)
        XCTAssertFalse(CATransaction.disableActions())
        CATransaction.commit()
        XCTAssertEqual(CATransaction.animationDuration(), 1.5)
        XCTAssertTrue(CATransaction.disableActions())
        CATransaction.commit()
        XCTAssertEqual(CATransaction.animationDuration(), 0.25)
        XCTAssertFalse(CATransaction.disableActions())
    }
    #endif
}
