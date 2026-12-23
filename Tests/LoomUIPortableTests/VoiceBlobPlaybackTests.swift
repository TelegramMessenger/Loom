import LoomCore
@testable import LoomUI
import XCTest

final class VoiceBlobPlaybackTests: XCTestCase {
    private let configs = LoomVoiceBlobConfig.backToFront(.list([.list([.double(0.5), .double(1)]), .list([.int(0), .int(0)]), .list([.int(0), .int(0)])])).filter(\.isVisible)

    func testALevelHeardBeforeTheFirstFrameWaitsForIt() {
        var playback = VoiceBlobPlayback()
        XCTAssertTrue(playback.hear(5, max: 10))
        XCTAssertFalse(playback.hear(1, max: 2))
        XCTAssertFalse(playback.retarget(at: 0))
        playback.start()
        XCTAssertTrue(playback.isActive)
        XCTAssertFalse(playback.isPlaying)
        XCTAssertTrue(playback.hear(20, max: 10))
        XCTAssertFalse(playback.retarget(at: 1))
        XCTAssertEqual(playback.level.target, 0)
        XCTAssertTrue(playback.flush(at: 2))
        XCTAssertFalse(playback.flush(at: 2))
        XCTAssertTrue(playback.isPlaying)
        XCTAssertEqual(playback.level.value, 0)
        XCTAssertEqual(playback.level.target, 1)
        XCTAssertEqual(playback.level.since, 2)
    }

    func testANewLevelStartsFromTheOneOnScreen() {
        var playback = VoiceBlobPlayback()
        _ = playback.hear(1, max: 1)
        playback.start()
        _ = playback.flush(at: 0)
        let shown = playback.level.current(at: 0.1)
        XCTAssertGreaterThan(shown, 0.4)
        XCTAssertLessThan(shown, 0.6)
        XCTAssertTrue(playback.hear(0.2, max: 1))
        XCTAssertTrue(playback.retarget(at: 0.1))
        XCTAssertEqual(playback.level.value, shown)
        XCTAssertEqual(playback.level.target, 0.2)
        XCTAssertTrue(playback.stop(at: 0.2))
        XCTAssertFalse(playback.isActive)
        XCTAssertEqual(playback.level.value, playback.level.target)
        XCTAssertLessThan(playback.level.value, shown)
        XCTAssertGreaterThan(playback.level.value, 0.2)
    }

    func testStoppingBeforeTheFirstFrameShowsNothingNew() {
        var playback = VoiceBlobPlayback()
        _ = playback.hear(1, max: 1)
        playback.start()
        XCTAssertFalse(playback.stop(at: 1))
        XCTAssertFalse(playback.flush(at: 1))
        XCTAssertFalse(playback.isActive)
        XCTAssertEqual(playback.level.value, 0)
        XCTAssertEqual(playback.level.target, 0)
        XCTAssertEqual(playback.heard, 1)
    }

    func testTheLevelTrackFollowsTheDecayWithoutAVisibleError() throws {
        for (size, value, target) in [(40.0, 0.0, 1.0), (400, 0, 1), (400, 1, 0.2), (2000, 0.3, 0.9), (0, 0, 1)] {
            let level = LoomVoiceBlobLevel(CGFloat(value), to: CGFloat(target), since: 3)
            let track = try XCTUnwrap(VoiceBlobLevelTrack(level, configs: configs, size: CGSize(width: size, height: size / 2)))
            XCTAssertEqual(track.duration, level.settling)
            XCTAssertEqual(track.levels.first ?? -1, level.value, accuracy: 1e-9)
            XCTAssertEqual(track.levels.last ?? -1, level.target, accuracy: 0.0011)
            guard case let .bezier(x1, y1, x2, y2) = track.timing else { return XCTFail("the timing is a curve") }
            XCTAssertEqual(x1, 1.0 / 3)
            XCTAssertEqual(x2, 2.0 / 3)
            let segments = track.levels.count - 1, points = 0.5 * CGFloat(size), reach = abs(level.target - level.value) * points
            for step in 0 ... 200 {
                let position = Double(step) / 200 * Double(segments), segment = min(segments - 1, Int(position)), x = position - Double(segment)
                let eased = 3 * (1 - x) * (1 - x) * x * y1 + 3 * (1 - x) * x * x * y2 + x * x * x
                let shown = track.levels[segment] + (track.levels[segment + 1] - track.levels[segment]) * CGFloat(eased)
                let exact = level.current(at: 3 + track.duration * Double(step) / 200)
                XCTAssertLessThan(abs(shown - exact) * points, max(0.05, reach * 0.001))
            }
        }
    }

    func testALargerMoveUsesMoreSegmentsAndASmallOneIsNotAnimated() {
        func segments(_ size: CGFloat, to target: CGFloat = 1, _ configs: [LoomVoiceBlobConfig]) -> Int? {
            VoiceBlobLevelTrack(LoomVoiceBlobLevel(0, to: target), configs: configs, size: CGSize(width: size, height: 1)).map { $0.levels.count - 1 }
        }
        XCTAssertEqual([1, 3, 8, 30, 90, 5000].map { segments($0, configs) }, [2, 3, 4, 6, 8, 8])
        XCTAssertEqual(segments(5000, []), 2)
        XCTAssertNil(segments(5000, to: 0.0004, configs))
    }
}
