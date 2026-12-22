import Foundation
import LoomCore
import XCTest

final class MenuMotionTests: XCTestCase {
    private let shape = CGRect(x: 10, y: 20, width: 200, height: 100)
    private let complete: Value = [1, 1, 1, 1]

    private func reveal(_ frames: [Value], band: Value = 0.25) -> LoomMenuReveal {
        LoomMenuReveal(["frames": .list(frames), "band": band])
    }

    func testDefaultClipGrowsFromTheChosenCornerAndFadesInBeforeItFinishes() {
        let plan = LoomMenuReveal(nil)
        let count = plan.frameCount(duration: 0.25)
        XCTAssertEqual(count, 31)
        XCTAssertEqual(plan.frameCount(duration: 0.001), 2)
        let first = plan.frame(at: 0, count: count, shape: shape, leading: false, upper: true)
        XCTAssertEqual(first.rect, CGRect(x: 110, y: 20, width: 100, height: 30))
        XCTAssertEqual(first.opacity, 0)
        let opaque = plan.frame(at: 9, count: count, shape: shape, leading: false, upper: true)
        XCTAssertEqual(opaque.fraction, 0.3)
        XCTAssertEqual(opaque.opacity, 1)
        XCTAssertEqual(opaque.rect.width, 186.60254, accuracy: 0.00001)
        XCTAssertEqual(opaque.rect.height, 82.17492, accuracy: 0.00001)
        XCTAssertEqual(plan.frame(at: count - 1, count: count, shape: shape, leading: false, upper: true).rect, shape)
    }

    func testDocumentFramesControlTheClipAndMirrorTheFadeBand() {
        let plan = reveal([[0.25, 0.5, 0.75, 0.125], complete])
        let count = plan.frameCount(duration: 0.25)
        guard count == 2 else { return XCTFail("Expected two document frames, got \(count)") }
        let first = plan.frame(at: 0, count: count, shape: shape, leading: true, upper: false)
        XCTAssertEqual(first.rect, CGRect(x: 10, y: 70, width: 50, height: 50))
        XCTAssertEqual(first.opacity, 0.75)
        let fade = plan.fade(at: 0, upper: false)
        XCTAssertEqual(fade.start, CGPoint(x: 0.5, y: 0.875))
        XCTAssertEqual(fade.end, CGPoint(x: 0.5, y: 0.625))
        XCTAssertEqual(plan.fade(at: 1, upper: true).end, CGPoint(x: 0.5, y: 1.25))
    }

    func testFrameAndBandLimitsAreInclusive() {
        let frames = Array(repeating: complete, count: 120)
        XCTAssertEqual(reveal(frames, band: 0).frameCount(duration: 0.25), 120)
        XCTAssertEqual(reveal(frames, band: 1).band, 1)
        XCTAssertEqual(reveal(frames + [complete]), LoomMenuReveal(nil))
        XCTAssertEqual(reveal([complete]), LoomMenuReveal(nil))
    }

    func testInvalidSamplesOrIncompleteEndingDiscardTheEntirePlan() {
        let fallback = LoomMenuReveal(nil)
        let invalid: [Value] = [[0, 0, 0], [1, 1.1, 1, 1], [1, 1, .double(.nan), 1], [1, 1, 1, .double(-0.1)]]
        for sample in invalid {
            XCTAssertEqual(reveal([complete, sample, complete]), fallback)
        }
        XCTAssertEqual(reveal([complete, [1, 1, 1, 0.9]]), fallback)
        XCTAssertEqual(reveal([complete, complete], band: 1.1), fallback)
    }

    func testBubbleOvershootsAndSettlesExactlyAtFullSize() throws {
        let values = LoomMenuBubble.openness
        XCTAssertEqual(LoomMenuBubble.duration, 1.0 / 3, accuracy: 1e-10)
        XCTAssertEqual(values.first, 0)
        XCTAssertEqual(try XCTUnwrap(values.max()), 1.00772, accuracy: 0.00001)
        XCTAssertEqual(values.last, 1)
        XCTAssertEqual(LoomMenuBubble.opacity(-0.1), 0)
        XCTAssertEqual(LoomMenuBubble.opacity(0.175), 0.5)
        XCTAssertEqual(LoomMenuBubble.opacity(0.5), 1)
    }
}
