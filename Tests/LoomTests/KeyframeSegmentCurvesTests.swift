@testable import LoomCore
import XCTest

final class KeyframeSegmentCurvesTests: XCTestCase {
    func testEverySegmentKeepsItsOwnCurve() throws {
        let curves = [Value](repeating: .string("linear"), count: 99) + [.string("easeIn")]
        let frames = try XCTUnwrap(LoomKeyframes.parse(.record([
            "x": .list((0...100).map { .int($0) }), "curves": .list(curves)
        ])))
        XCTAssertEqual(frames.curves?.count, 100)
        XCTAssertEqual(frames.curves?.last, .named("easeIn"))
    }

    func testCurvesStopAtTheKeyframeLimit() throws {
        let frames = try XCTUnwrap(LoomKeyframes.parse(.record([
            "x": .list([.int(0), .int(1)]),
            "curves": .list([Value](repeating: .string("easeIn"), count: LoomKeyframes.maxFrames + 1))
        ])))
        XCTAssertEqual(frames.curves?.count, LoomKeyframes.maxFrames)
    }
}
