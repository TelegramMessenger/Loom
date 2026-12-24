import Foundation
import LoomCoreAnimation
@_spi(LoomDesktop) @testable import LoomNavigation
import XCTest

final class PageTurnTests: XCTestCase {
    private let spring = LoomAnimationTiming(kind: .spring(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5), duration: 0.4, delay: 0)

    private func check(_ frame: LoomPageTurn.Frame, _ upperX: CGFloat, _ lowerX: CGFloat, _ backdrop: Double, _ opacity: Double, line: UInt = #line) {
        for (shown, wanted) in [(frame.upperX, upperX), (frame.lowerX, lowerX), (CGFloat(frame.backdrop), CGFloat(backdrop)), (CGFloat(frame.opacity), CGFloat(opacity))] {
            XCTAssertEqual(shown, wanted, accuracy: 0.0001, line: line)
        }
    }

    func testAPushBringsThePageInWhileThePageBelowMovesAThirdAway() {
        let push = LoomPageTurn(isPush: true, width: 600, duration: 0.4)
        XCTAssertEqual(push.duration, 0.4)
        check(push.frame(at: 0), 600, 0, 0, 1)
        let progress = spring.progress(at: 0.1), fade = LoomAnimationTiming(kind: spring.kind, duration: 0.4 / 3, delay: 0).progress(at: 0.1)
        check(push.frame(at: 0.1), 600 * (1 - progress), -200 * progress, fade, 1)
        check(push.frame(at: 0.4), 0, -200, 1, 1)
    }

    func testAPopTakesTheSameWayBack() {
        let pop = LoomPageTurn(isPush: false, width: 600, duration: 0.4), progress = spring.progress(at: 0.1)
        check(pop.frame(at: 0), 0, -200, 1, 1)
        XCTAssertEqual(pop.frame(at: 0.1).upperX, 600 * progress, accuracy: 0.0001)
        XCTAssertEqual(pop.frame(at: 0.1).lowerX, -200 * (1 - progress), accuracy: 0.0001)
        check(pop.frame(at: 0.4), 600, 0, 0, 1)
    }

    func testAPopStartsFromWhatIsShown() {
        let shown = LoomPageTurn(isPush: true, width: 600, duration: 0.4).frame(at: 0.05), pop = LoomPageTurn(isPush: false, width: 600, duration: 0.4, shown: shown)
        XCTAssertEqual(pop.frame(at: 0), shown)
        check(pop.frame(at: 1), 600, 0, 0, 1)
    }

    func testAFinishedSwipeKeepsThePageAsFadedAsTheFingerLeftIt() {
        let swipe = LoomPageTurn.swipe(by: 180, width: 600)
        XCTAssertEqual(swipe.travelled, 180)
        check(swipe.frame, 180, -140, 1, 0.4)
        let pop = LoomPageTurn(isPush: false, width: 600, duration: 0.4, shown: swipe.frame)
        XCTAssertEqual(pop.frame(at: 0), swipe.frame)
        check(pop.frame(at: 0.4), 600, 0, 0, 0.4)
    }

    func testACancelledSwipeReturnsAndIsOpaqueAfterHalfTheTime() {
        let shown = LoomPageTurn.swipe(by: 90, width: 600).frame, back = LoomPageTurn(returningFrom: shown, width: 600, duration: 0.4)
        XCTAssertEqual(back.frame(at: 0), shown)
        XCTAssertEqual(back.frame(at: 0.1).upperX, 90 * (1 - spring.progress(at: 0.1)), accuracy: 0.0001)
        XCTAssertEqual(back.frame(at: 0.2).opacity, 1)
        check(back.frame(at: 0.4), 0, -200, 1, 1)
    }
}
