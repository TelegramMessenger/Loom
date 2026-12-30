import LoomCore
import XCTest
@testable import LoomUI

final class SegmentedControlInputTests: XCTestCase {
    private var now = 10.0

    private func layout(_ labels: [String], _ size: MetalGlassSegmentSize) -> MetalGlassSegmentedLayout {
        MetalGlassSegmentedLayout(labels: labels, advances: labels.map { Double($0.count) * 8 }, size: size)
    }

    private final class Input: GlassSegmentedInput {
        var time: () -> Double = { 0 }
        override func receiptTime() -> Double { time() }

        override func move(to index: Int, animated: Bool) {
            model.setSelected(index, animated: animated, time: receiptTime(), frames: model.frameGrid == nil ? nil : model.latency.animatedSelectionFrames)
        }
    }

    private func input(selected: Int = 0) -> Input {
        let input = Input(layout: layout(["Day", "Week"], .large), selected: selected)
        input.time = { [unowned self] in now }
        return input
    }

    private func middle(_ input: GlassSegmentedInput, _ index: Int) -> CGPoint {
        CGPoint(x: input.model.layout.pillFrames[index].midX, y: input.model.layout.pillFrames[index].midY)
    }

    func testATapSelectsAndTheValueThatFollowsMovesNothing() {
        let input = input()
        input.press(at: middle(input, 1))
        now += 0.1
        XCTAssertEqual(input.release(at: middle(input, 1)), 1)
        XCTAssertNil(input.release(at: middle(input, 1)))
        XCTAssertFalse(input.configure(labels: ["Day", "Week"], size: .large, selected: 1) { layout(["Day", "Week"], .large) })
        XCTAssertTrue(input.configure(labels: ["Day", "Week"], size: .large, selected: 0) { layout(["Day", "Week"], .large) })
        XCTAssertEqual(input.model.selected, 0)
    }

    func testAValueDoesNotMoveAPressedControl() {
        let input = input()
        input.press(at: middle(input, 0))
        XCTAssertFalse(input.configure(labels: ["Day", "Week"], size: .large, selected: 1) { layout(["Day", "Week"], .large) })
        let frame = input.frame(at: now, dark: true, key: false, origin: .zero)
        XCTAssertTrue(frame.dark)
        XCTAssertFalse(frame.key)
        input.cancel()
        XCTAssertFalse(input.model.pressing)
    }

    func testNewLabelsAreMeasuredAndKeepTheSelection() {
        let input = input(selected: 1)
        let width = input.model.layout.controlSize.width
        XCTAssertFalse(input.configure(labels: ["Morning", "Evening"], size: .large, selected: nil) { layout(["Morning", "Evening"], .large) })
        XCTAssertGreaterThan(input.model.layout.controlSize.width, width)
        XCTAssertEqual(input.model.selected, 1)
        XCTAssertFalse(input.configure(labels: ["Morning", "Evening"], size: .extraLarge, selected: 0) { layout(["Morning", "Evening"], .extraLarge) })
        XCTAssertEqual(input.size, .extraLarge)
        XCTAssertEqual(input.model.selected, 0)
    }

    func testAnAnimatedSelectionSettles() {
        let input = input()
        input.select(1, animated: true)
        now += 0.05
        XCTAssertTrue(input.model.state(at: now).animating)
        now += 5
        XCTAssertFalse(input.model.state(at: now).animating)
        XCTAssertEqual(input.frame(at: now, dark: false, key: true, origin: input.origin(in: .zero)).state.rect.midX, input.model.layout.pillFrames[1].midX, accuracy: 0.01)
    }

    func testAReplayedClockSetsTheTimingOfTheLens() {
        let grid = MetalGlassSegmentedLens.FrameGrid(origin: 9, period: 1.0 / 120)
        let input = input()
        input.model.frameGrid = grid
        input.model.latency.releaseStallFrames = 0
        input.press(at: middle(input, 0))
        XCTAssertEqual(input.model.frameGrid?.origin, 9)
        XCTAssertEqual(input.model.latency.releaseStallFrames, 0)
        XCTAssertEqual(input.receiptTime(), 10)
    }

    func testWithoutAReplayTheScreenTellsTheTime() {
        let frames = LoomScreenFrames()
        frames.hostTime = { 42 }
        XCTAssertEqual(frames.modelTime, 42)
        XCTAssertNil(frames.frameGrid)
    }

    func testWithoutAReplayASelectionStartsWithAFrameOfTheScreen() {
        let frames = LoomScreenFrames()
        frames.hostTime = { [unowned self] in now }
        frames.deliver(timestamp: 10, target: 10.1, refresh: 0.1)
        let input = input()
        input.model.frameGrid = frames.frameGrid
        input.time = frames.hostTime
        XCTAssertTrue(input.configure(labels: ["Day", "Week"], size: .large, selected: 1) { layout(["Day", "Week"], .large) })
        XCTAssertEqual(input.model.state(at: 10.05).rect, input.model.layout.pillFrames[0])
        XCTAssertEqual(input.model.state(at: 15).rect, input.model.layout.pillFrames[1])
    }

    func testPointsAreMeasuredFromTheCentredControl() {
        let input = input()
        let control = input.model.layout.controlSize
        let host = CGSize(width: control.width + 20, height: control.height + 10)
        XCTAssertEqual(input.localPoint(CGPoint(x: 30, y: 9), hostSize: host), CGPoint(x: 20, y: 4))
        XCTAssertEqual(input.origin(in: CGRect(origin: CGPoint(x: 5, y: 6), size: host)), CGPoint(x: 15, y: 11))
        input.origin = CGPoint(x: 10, y: 5)
        let second = input.pillFrames()[1]
        XCTAssertEqual(input.index(at: CGPoint(x: second.midX, y: second.midY)), 1)
        input.press(at: CGPoint(x: second.midX, y: second.midY))
        XCTAssertNil(input.release(at: nil))
        XCTAssertFalse(input.model.pressing)
    }
}
