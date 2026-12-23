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

    func testFramesAndEventsAtCommonDisplayRates() {
        for (fps, hz) in [(5, 90), (25, 120), (30, 144)] {
            let clip = LoomSpriteClip(name: "walk", frames: [4, 5, 6], fps: Float(fps),
                                      events: [LoomSpriteEvent(frame: 1, name: "step")])
            let sheet = LoomSpriteSheet(image: "walk", frameWidth: 8, frameHeight: 8, columns: 7, clips: [clip])
            var animator = LoomSpriteAnimator()
            for tick in 1...(2 * hz) {
                var events: [String] = []
                animator.advance(1 / Double(hz), sheet: sheet, event: { _, name in events.append(name) }, ended: { _ in })
                let frame = tick * fps / hz
                let previous = (tick - 1) * fps / hz
                XCTAssertEqual(animator.frame(in: sheet), clip.frames[frame % 3], "\(fps) fps at \(hz) Hz, tick \(tick)")
                XCTAssertEqual(events, frame != previous && frame % 3 == 1 ? ["step"] : [])
            }
        }
    }

    func testRateChangesAndSeekingDiscardThePreviousClockOrigin() {
        var sheet = LoomSpriteSheet(image: "walk", frameWidth: 8, frameHeight: 8, columns: 3,
                                    clips: [LoomSpriteClip(name: "walk", frames: [0, 1, 2], fps: 5)])
        var animator = LoomSpriteAnimator()
        func advance(_ dt: Double) {
            animator.advance(dt, sheet: sheet, event: { _, _ in }, ended: { _ in })
        }
        advance(0.25)
        var reference = LoomSpriteAnimator()
        reference.seek(0.25, sheet: sheet)
        XCTAssertEqual(animator, reference)
        sheet.clips[0].fps = 10
        advance(0.04)
        XCTAssertEqual(animator.index, 1)
        advance(0.02)
        XCTAssertEqual(animator.index, 2)
        animator.seek(0, sheet: sheet)
        advance(0.09999)
        XCTAssertEqual(animator.index, 0)
        animator.play(0, restart: true)
        advance(0.09999)
        XCTAssertEqual(animator.index, 0)
        advance(0.00002)
        XCTAssertEqual(animator.index, 1)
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
