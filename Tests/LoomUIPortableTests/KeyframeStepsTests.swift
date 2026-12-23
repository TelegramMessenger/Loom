import XCTest
@testable import LoomUI

final class KeyframeStepsTests: XCTestCase {
    private func steps(_ words: [String], _ times: [Double]? = nil) -> LoomKeyframeSteps {
        LoomKeyframeSteps(count: words.count, times: times) { words[$0] == words[$0 - 1] }
    }

    func testEveryStepLastsEquallyLong() {
        let track = steps(["a", "b", "a", "c"])
        XCTAssertEqual(track.kept, [0, 1, 2, 3])
        XCTAssertEqual(track.times, [0, 0.25, 0.5, 0.75, 1])
    }

    func testGivenTimesSayWhenAStepBegins() {
        XCTAssertEqual(steps(["a", "b", "a"], [0, 0.5, 0.9]).times, [0, 0.5, 0.9, 1])
        XCTAssertEqual(steps(["a", "b"], [0, 0.2, 1]).times, [0, 0.5, 1])
    }

    func testARepeatedValueContinuesTheStepBeforeIt() {
        let track = steps(["a", "a", "b", "b", "b", "a"], [0, 0.1, 0.3, 0.4, 0.5, 0.8])
        XCTAssertEqual(track.kept, [0, 2, 5])
        XCTAssertEqual(track.times, [0, 0.3, 0.8, 1])
        XCTAssertEqual(steps(["a", "a", "a"]), LoomKeyframeSteps(count: 1, times: [0]) { _ in true })
    }

    func testTheFirstStepIsNeverCompared() {
        var asked: [Int] = []
        _ = LoomKeyframeSteps(count: 3, times: nil) { asked.append($0); return false }
        XCTAssertEqual(asked, [1, 2])
    }
}
