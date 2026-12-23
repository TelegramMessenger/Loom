@testable import LoomUI
import XCTest

final class ScreenReadinessTests: XCTestCase {
    private var log: [String] = []

    private func note(_ name: String) -> () -> Void {
        { [unowned self] in log.append(name) }
    }

    func testWaitersRunOnceInOrderAfterTheScreenAnnouncesItself() {
        let screen = LoomScreenReadiness()
        _ = screen.wait(note("first"))
        _ = screen.wait(note("second"))
        XCTAssertEqual(log, [])
        screen.finish(note("ready"))
        screen.finish(note("again"))
        XCTAssertEqual(log, ["ready", "first", "second"])
        XCTAssertTrue(screen.isReady)
    }

    func testAReadyScreenRunsTheActionAtOnce() {
        let screen = LoomScreenReadiness()
        screen.isReady = true
        screen.wait(note("now"))()
        XCTAssertEqual(log, ["now"])
        screen.finish(note("ready"))
        XCTAssertEqual(log, ["now"], "a screen that was marked ready is not announced")
    }

    func testACancelledWaitDoesNotRunAndTheOthersDo() {
        let screen = LoomScreenReadiness()
        _ = screen.wait(note("first"))
        let cancel = screen.wait(note("second"))
        _ = screen.wait(note("third"))
        cancel()
        cancel()
        screen.finish {}
        XCTAssertEqual(log, ["first", "third"])
    }

    func testAnActionThatWaitsAgainOrFinishesAgainRunsAtOnce() {
        let screen = LoomScreenReadiness()
        _ = screen.wait { [unowned self] in
            screen.finish(note("again"))
            _ = screen.wait(note("inner"))
        }
        _ = screen.wait(note("last"))
        screen.finish(note("ready"))
        XCTAssertEqual(log, ["ready", "inner", "last"])
    }

    func testAWaitThatIsCancelledByTheAnnouncementDoesNotRun() {
        let screen = LoomScreenReadiness()
        let cancel = screen.wait(note("push"))
        screen.finish(cancel)
        XCTAssertEqual(log, [])
    }

    func testAWaitThatIsCancelledByAnEarlierOneDoesNotRun() {
        let screen = LoomScreenReadiness()
        var cancel: () -> Void = {}
        _ = screen.wait { cancel() }
        cancel = screen.wait(note("cancelled"))
        _ = screen.wait(note("last"))
        screen.finish {}
        XCTAssertEqual(log, ["last"])
    }
}
