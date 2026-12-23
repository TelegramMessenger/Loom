import LoomCoreAnimation
import XCTest

final class TrackSamplingTests: XCTestCase {
    func testEmptyAndSingleValueTracks() {
        XCTAssertEqual(LoomTrackSampling.value([], at: 0.5), 0)
        XCTAssertEqual(LoomTrackSampling.value([7], at: 0), 7)
        XCTAssertEqual(LoomTrackSampling.value([7], at: 0.5), 7)
        XCTAssertEqual(LoomTrackSampling.value([7], at: 2), 7)
    }

    func testEvenTimesInterpolateBetweenNeighbours() {
        let values = [0.0, 10, 20]
        XCTAssertEqual(LoomTrackSampling.value(values, at: -1), 0)
        XCTAssertEqual(LoomTrackSampling.value(values, at: 0), 0)
        XCTAssertEqual(LoomTrackSampling.value(values, at: 0.25), 5)
        XCTAssertEqual(LoomTrackSampling.value(values, at: 0.5), 10)
        XCTAssertEqual(LoomTrackSampling.value(values, at: 0.75), 15)
        XCTAssertEqual(LoomTrackSampling.value(values, at: 1), 20)
        XCTAssertEqual(LoomTrackSampling.value(values, at: 2), 20)
    }

    func testExplicitTimesAreUsedWhenTheyMatchTheValueCount() {
        let values = [0.0, 10, 20], times = [0.0, 0.2, 1]
        XCTAssertEqual(LoomTrackSampling.value(values, times: times, at: 0.1), 5)
        XCTAssertEqual(LoomTrackSampling.value(values, times: times, at: 0.2), 10)
        XCTAssertEqual(LoomTrackSampling.value(values, times: times, at: 0.6), 15)
        XCTAssertEqual(LoomTrackSampling.value(values, times: times, at: 1), 20)
    }

    func testMismatchedTimesFallBackToEvenSpacing() {
        let values = [0.0, 10, 20]
        XCTAssertEqual(LoomTrackSampling.value(values, times: [0, 1], at: 0.5), 10)
        XCTAssertEqual(LoomTrackSampling.value(values, times: [], at: 0.25), 5)
    }
}
