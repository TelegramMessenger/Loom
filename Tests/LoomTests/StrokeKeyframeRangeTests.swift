import LoomCoreAnimation
import XCTest

final class StrokeKeyframeRangeTests: XCTestCase {
    func testLinearSegmentAcrossOppositeExtremes() throws {
        let limit = Double.greatestFiniteMagnitude
        let track = try XCTUnwrap(StrokeKeyframes(keyTimes: [0, 1], values: [-limit, limit], segments: [.linear]))
        XCTAssertEqual(track.value(at: 0.5), 0)
        XCTAssertEqual(try XCTUnwrap(track.value(at: 0.75)) / limit, 0.5, accuracy: 1e-14)
    }

    func testEasedSegmentStartsAtItsInteriorKey() throws {
        let limit = Double.greatestFiniteMagnitude
        let track = try XCTUnwrap(StrokeKeyframes(keyTimes: [0, 0.5, 1], values: [0, limit, -limit], segments: [.hold, .eased(.easeInOut)]))
        XCTAssertEqual(track.value(at: 0.25), 0)
        XCTAssertEqual(track.value(at: 0.5), limit)
        XCTAssertEqual(track.value(at: 0.75), 0)
    }
}
