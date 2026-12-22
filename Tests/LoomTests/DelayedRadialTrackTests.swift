import LoomGeometry
import XCTest

final class DelayedRadialTrackTests: XCTestCase {
    func testInstantChangeWaitsForDelay() {
        let track = RadialProgressTrack(from: 1, to: 0, start: 10, delay: 2, duration: 0, curve: .linear)
        XCTAssertEqual(track.value(at: 11), 1)
        XCTAssertFalse(track.isFinished(at: 11))
        XCTAssertEqual(track.value(at: 12), 0)
        XCTAssertTrue(track.isFinished(at: 12))
    }

    func testFinishedTrackReturnsExactTarget() {
        let track = RadialProgressTrack(from: 1, to: 0, start: 100, delay: 0, duration: 0.3, curve: .linear)
        XCTAssertEqual(track.value(at: track.end), 0)
        XCTAssertEqual(track.value(at: 100.15), 0.5, accuracy: 1e-10)
    }
}
