import LoomCoreAnimation
import XCTest

final class KeyframePlaybackTests: XCTestCase {
    func testNoSuccessfulMirrorKeepsTheCompletionAtTheEnd() {
        var playback = LoomKeyframePlayback()
        XCTAssertFalse(playback.mirrored(0, false))
        XCTAssertFalse(playback.mirrored(1, false))
        XCTAssertFalse(playback.played)
        XCTAssertNil(playback.completionOwner)
    }

    func testOnlyTheFirstSuccessOwnsTheCompletion() {
        var playback = LoomKeyframePlayback()
        XCTAssertFalse(playback.mirrored(0, false))
        XCTAssertTrue(playback.mirrored(1, true))
        XCTAssertFalse(playback.mirrored(2, true))
        XCTAssertTrue(playback.played)
        XCTAssertEqual(playback.completionOwner, 1)
    }

    func testEverySuccessIsPlayed() {
        var playback = LoomKeyframePlayback()
        _ = playback.mirrored(4, true)
        _ = playback.mirrored(7, true)
        XCTAssertTrue(playback.played)
        XCTAssertEqual(playback.completionOwner, 4)
    }
}
