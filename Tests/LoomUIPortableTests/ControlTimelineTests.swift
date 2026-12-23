import XCTest
@testable import LoomCore
@testable import LoomUI

final class PortableControlTimelineTests: XCTestCase {
    func testControlTimelineInterpolatesParametersAndFiresEventsOnce() {
        let keyframes = LoomKeyframes(values: [:], times: [0, 0.5, 1], duration: 1, timing: .named("linear"))
        var k = keyframes
        k.params = ["width": [34, 60, 18], "speed": [0.24, 6.5, 6.5]]
        k.events = [LoomKeyframeEvent(at: 0.5, name: "spin", arguments: [.int(7)])]
        let timeline = LoomControlTimeline(k, start: 0)
        let first = timeline.step(at: 0, reduced: false)
        XCTAssertEqual(first.values?["width"] ?? -1, 34, accuracy: 1e-9)
        let middle = timeline.step(at: 0.5, reduced: false)
        XCTAssertEqual(middle.values?["width"] ?? -1, 60, accuracy: 1e-9)
        XCTAssertEqual(middle.values?["speed"] ?? -1, 6.5, accuracy: 1e-9)
        XCTAssertEqual(middle.events.map(\.name), ["spin"])
        XCTAssertEqual(middle.events.first?.arguments, [.int(7)])
        XCTAssertTrue(timeline.step(at: 0.75, reduced: false).events.isEmpty)
        let end = timeline.step(at: 1, reduced: false)
        XCTAssertEqual(end.values?["width"] ?? -1, 18, accuracy: 1e-9)
        XCTAssertTrue(timeline.finished)
    }

    func testControlTimelineUsesPortableCurveTimingAndReducedMotionSettles() {
        var k = LoomKeyframes(values: [:], duration: 1, timing: .bezier(0.42, 0, 1, 1))
        k.params = ["width": [0, 100]]
        k.events = [LoomKeyframeEvent(at: 0.5, name: "spin")]
        let timeline = LoomControlTimeline(k, start: 0)
        let eased = timeline.step(at: 0.5, reduced: false).values?["width"] ?? -1
        XCTAssertGreaterThan(eased, 0)
        XCTAssertLessThan(eased, 50)
        let reduced = LoomControlTimeline(k, start: 0)
        let settled = reduced.step(at: 0, reduced: true)
        XCTAssertEqual(settled.values?["width"] ?? -1, 100, accuracy: 1e-9)
        XCTAssertTrue(settled.events.isEmpty)
        XCTAssertTrue(reduced.finished)
    }
}
