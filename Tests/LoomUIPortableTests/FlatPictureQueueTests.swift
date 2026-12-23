import XCTest
@testable import LoomUI

final class FlatPictureQueueTests: XCTestCase {
    private var queue = FlatPictureQueue<String>()

    private func endFrame() -> [String]? {
        queue.endFrame { $0.hasPrefix("text") }.map { taken in (taken.first.map { ["alone: " + $0] } ?? []) + taken.rest }
    }

    private func draw(_ jobs: String..., async: Bool = false, repaint: Bool = false) -> [Bool] {
        jobs.map { queue.add($0, async: async, repaint: repaint) }
    }

    func testAPictureOutsideAFrameIsDrawnAtOnce() {
        XCTAssertEqual(draw("a"), [false])
        XCTAssertEqual(queue.takeRepaints(), [])
        XCTAssertEqual(queue.takeBatch(), [])
        queue.beginFrame()
        XCTAssertNil(endFrame())
    }

    func testPicturesOfAFrameWaitForItsOuterEnd() {
        queue.beginFrame()
        XCTAssertEqual(draw("a"), [true])
        queue.beginFrame()
        XCTAssertEqual(draw("b"), [true])
        XCTAssertNil(endFrame())
        XCTAssertEqual(draw("c"), [true])
        XCTAssertEqual(endFrame(), ["a", "b", "c"])
        XCTAssertEqual(draw("d"), [false])
    }

    func testTheFirstTextEverIsDrawnAloneBeforeTheOthers() {
        queue.beginFrame()
        _ = draw("a")
        XCTAssertEqual(endFrame(), ["a"])
        queue.beginFrame()
        _ = draw("b", "text 1", "text 2", "c")
        XCTAssertEqual(endFrame(), ["alone: text 1", "b", "text 2", "c"])
        queue.beginFrame()
        _ = draw("d", "text 3")
        XCTAssertEqual(endFrame(), ["d", "text 3"])
    }

    func testAFrameWithOneTextHasNothingElseToDraw() {
        queue.beginFrame()
        _ = draw("text")
        XCTAssertEqual(endFrame(), ["alone: text"])
    }

    func testLaterPicturesAreTakenOnceAndInOrder() {
        queue.beginFrame()
        XCTAssertEqual(draw("a", "b", async: true), [true, true])
        XCTAssertNil(endFrame())
        XCTAssertEqual(draw("c", async: true), [true])
        XCTAssertEqual(queue.takeBatch(), ["a", "b", "c"])
        XCTAssertEqual(queue.takeBatch(), [])
    }

    func testAFewRepaintsAreDrawnAtOnceAndManyLineUpBehindTheBatch() {
        XCTAssertEqual(draw("1", "2", "3", "4", repaint: true), [true, true, true, true])
        XCTAssertEqual(queue.takeRepaints(), ["1", "2", "3", "4"])
        XCTAssertEqual(queue.takeRepaints(), [])
        _ = draw("a", async: true)
        _ = draw("1", "2", "3", "4", "5", async: true, repaint: true)
        XCTAssertEqual(queue.takeRepaints(), [])
        XCTAssertEqual(queue.takeBatch(), ["a", "1", "2", "3", "4", "5"])
        XCTAssertEqual(queue.takeRepaints(), [])
    }

    func testARepaintIsNeverPartOfTheFrameOrTheBatch() {
        queue.beginFrame()
        _ = draw("a", repaint: true)
        _ = draw("b", async: true, repaint: true)
        XCTAssertNil(endFrame())
        XCTAssertEqual(queue.takeRepaints(), ["a", "b"])
    }
}
