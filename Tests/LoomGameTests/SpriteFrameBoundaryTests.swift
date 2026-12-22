import XCTest
@testable import LoomGame

final class SpriteFrameBoundaryTests: XCTestCase {
    func testSplitUpdatesDeliverTheSameFrameEvent() {
        let clip = LoomSpriteClip(name: "walk", frames: [4, 5], fps: 10,
                                  events: [LoomSpriteEvent(frame: 1, name: "step")])
        let sheet = LoomSpriteSheet(image: "walk", frameWidth: 8, frameHeight: 8, columns: 6, clips: [clip])
        var split = LoomSpriteAnimator()
        var single = LoomSpriteAnimator()
        var events: [String] = []
        for _ in 0..<6 {
            split.advance(1.0 / 60, sheet: sheet, event: { _, name in events.append(name) }, ended: { _ in })
        }
        single.advance(0.1, sheet: sheet, event: { _, _ in }, ended: { _ in })
        XCTAssertEqual(split, single)
        XCTAssertEqual(split.frame(in: sheet), 5)
        XCTAssertEqual(events, ["step"])
        XCTAssertEqual(split.time, 0)
    }

    func testOneShotEndsOnlyAtTheBoundary() {
        let clip = LoomSpriteClip(name: "flash", frames: [0], fps: 10, loop: false)
        let sheet = LoomSpriteSheet(image: "flash", frameWidth: 8, frameHeight: 8, columns: 1, clips: [clip])
        var animator = LoomSpriteAnimator()
        var ends: [Int] = []
        for _ in 0..<5 {
            animator.advance(1.0 / 60, sheet: sheet, event: { _, _ in }, ended: { ends.append($0) })
        }
        XCTAssertFalse(animator.finished)
        XCTAssertTrue(ends.isEmpty)
        animator.advance(1.0 / 60, sheet: sheet, event: { _, _ in }, ended: { ends.append($0) })
        XCTAssertTrue(animator.finished)
        XCTAssertEqual(ends, [0])
    }
}
