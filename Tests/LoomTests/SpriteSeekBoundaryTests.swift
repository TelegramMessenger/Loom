import LoomGame
import XCTest

final class SpriteSeekBoundaryTests: XCTestCase {
    func testSeekingPastAOneShotClipMatchesFinishedPlayback() {
        let clip = LoomSpriteClip(name: "flash", frames: [4, 5], fps: 8, loop: false)
        let sheet = LoomSpriteSheet(image: "flash", frameWidth: 8, frameHeight: 8, columns: 6, clips: [clip])

        for elapsed in [0.1875, 0.25, 0.3125, 0.4375] {
            var sought = LoomSpriteAnimator()
            sought.seek(elapsed, sheet: sheet)
            var played = LoomSpriteAnimator()
            played.advance(elapsed, sheet: sheet, event: { _, _ in }, ended: { _ in })
            XCTAssertEqual(played.frame(in: sheet), 5)
            XCTAssertEqual(played.finished, elapsed >= 0.25)
            XCTAssertEqual(played.time, elapsed < 0.25 ? 0.0625 : 0)
            XCTAssertEqual(sought, played, "elapsed: \(elapsed)")
        }
    }

    func testSeekAtTheEndOfAClipMatchesItsPlaybackBoundary() {
        let end = 29.0 / 25
        for loop in [false, true] {
            let clip = LoomSpriteClip(name: "walk", frames: (0..<29).map(Int32.init), fps: 25, loop: loop)
            let sheet = LoomSpriteSheet(image: "walk", frameWidth: 8, frameHeight: 8, columns: 29, clips: [clip])
            var player = LoomSpriteAnimator()
            player.seek((5.0 / 25).nextDown, sheet: sheet)
            XCTAssertEqual(player.frame(in: sheet), 4)
            XCTAssertGreaterThan(player.time, 0)
            XCTAssertLessThan(player.time, 1.0 / 25)

            player.seek(end.nextDown, sheet: sheet)
            XCTAssertEqual(player.frame(in: sheet), 28)
            XCTAssertFalse(player.finished)

            player.seek(end, sheet: sheet)
            XCTAssertEqual(player.frame(in: sheet), loop ? 0 : 28)
            XCTAssertEqual(player.finished, !loop)
            XCTAssertEqual(player.time, 0)
        }
    }
}
