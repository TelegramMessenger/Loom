import XCTest
@testable import LoomUI

final class MotionReachTests: XCTestCase {
    func testScalesAndPositionsAreCollectedFromEveryTrack() {
        let reach = LoomMotionReach([.inPlace, .scale([0.5, -1.5]), .turn, .position([CGPoint(x: 4, y: 8), CGPoint(x: -2, y: 10)]), .scale([1.2])])
        XCTAssertEqual(reach, .bounded(scale: 1.5, positions: CGRect(x: -2, y: 8, width: 6, height: 2)))
    }

    func testALayerThatStaysInPlaceHasNoReach() {
        XCTAssertEqual(LoomMotionReach([LoomMotionTrack]()), .bounded(scale: nil, positions: nil))
        XCTAssertEqual(LoomMotionReach([.inPlace]), .bounded(scale: nil, positions: nil))
        XCTAssertEqual(LoomMotionReach([.turn]), .bounded(scale: 1, positions: nil))
    }

    func testAnUnknownTrackEndsTheSearch() {
        var read = 0
        let tracks = [LoomMotionTrack.turn, .unknown, .turn].lazy.map { track -> LoomMotionTrack in
            read += 1
            return track
        }
        XCTAssertEqual(LoomMotionReach(tracks), .anywhere)
        XCTAssertEqual(read, 2)
    }

    func testOnlyTheValuesOfTheAnimatedPropertyAreRead() {
        func track(_ path: String, scales: [CGFloat]? = nil, points: [CGPoint]? = nil) -> LoomMotionTrack {
            LoomMotionTrack(path: path, scales: { scales }, points: { points })
        }
        XCTAssertEqual(track("opacity"), .inPlace)
        XCTAssertEqual(track("transform.rotation.z"), .turn)
        XCTAssertEqual(track("transform.scale", scales: [2]), .scale([2]))
        XCTAssertEqual(track("transform.scale", points: [.zero]), .unknown)
        XCTAssertEqual(track("position", points: [.zero]), .position([.zero]))
        XCTAssertEqual(track("position", scales: [2]), .unknown)
        XCTAssertEqual(track("bounds", scales: [2], points: [.zero]), .unknown)
    }

    func testACurveThatOvershootsIsNotBounded() {
        XCTAssertTrue(LoomMotionTrack.curveStaysBetweenItsEnds(0, 1))
        XCTAssertFalse(LoomMotionTrack.curveStaysBetweenItsEnds(-0.2, 1))
        XCTAssertFalse(LoomMotionTrack.curveStaysBetweenItsEnds(0.4, 1.3))
    }
}
