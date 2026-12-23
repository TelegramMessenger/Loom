import Foundation
@testable import LoomCore
import XCTest

final class LinearPlaybackClockTests: XCTestCase {
    private func run(_ duration: Double, begin: Double? = 1000, offset: Double = 0, speed: Float = 1, at t: Double = 1000) -> LoomLinearPlayback {
        var run = LoomLinearPlayback()
        _ = run.apply(.init(duration: duration, begin: begin, offset: offset, speed: speed, seek: nil), at: t, width: 0, scrubber: .zero, attached: false)
        return run
    }

    func testTheFractionFollowsTheClockAtItsSpeedAndStopsAtTheEnd() {
        let run = run(100, offset: 20, speed: 2)
        XCTAssertEqual([990, 1000, 1010, 1040, 2000].map(run.fraction), [0, 0.2, 0.4, 1, 1])
        XCTAssertEqual(LoomLinearPlayback().fraction(at: 5), 1)
        XCTAssertEqual(self.run(100, at: 1200).fraction(at: 1200), 1)
    }

    func testAPausedRunHoldsAndABackwardRunEndsAtZero() {
        XCTAssertEqual(run(100, offset: 25, speed: 0).fraction(at: 5000), 0.25)
        let back = run(10, offset: 5, speed: -1)
        XCTAssertEqual([1000, 1002, 1009].map(back.fraction), [0.5, 0.3, 0])
        XCTAssertNil(back.wait(at: 1005, steps: 100))
    }

    func testTheNextStepIsDueWhenTheBarReachesAnotherPixel() {
        let run = run(100, offset: 20, speed: 2)
        XCTAssertEqual(run.wait(at: 1000, steps: 100), 0.5)
        XCTAssertEqual(run.wait(at: 1039.75, steps: 100), 0.25)
        XCTAssertNil(run.wait(at: 1040, steps: 100))
        XCTAssertNil(run.wait(at: 1000, steps: 0))
        XCTAssertNil(self.run(100, speed: 0).wait(at: 1000, steps: 100))
        XCTAssertEqual(self.run(10, begin: 1003).wait(at: 1000, steps: 100), 3)
    }

    func testBrokenNumbersStayInsideTheBar() {
        for (duration, offset, speed) in [(0, 0, 1), (-5, 0, 1), (.nan, 1, 1), (.infinity, 1, 1), (10, .nan, 1), (10, .infinity, 1), (10, 1, .nan), (10, 1, .infinity)] as [(Double, Double, Float)] {
            let run = run(duration, offset: offset, speed: speed)
            XCTAssertTrue((0...1).contains(run.fraction(at: 1006)), "\(duration) \(offset) \(speed)")
            if let wait = run.wait(at: 1006, steps: 100) { XCTAssertTrue(wait.isFinite && wait > 0, "\(duration) \(offset) \(speed)") }
        }
    }
}
