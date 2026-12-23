import LoomCore
import XCTest
@testable import LoomUI

final class ViewportFlightTests: XCTestCase {
    private let resting = CGRect(x: 160, y: 210, width: 120, height: 40), rowCenter = CGPoint(x: 150, y: 230)

    private func frames(_ tracks: [String: Value]) throws -> LoomKeyframes {
        try XCTUnwrap(LoomKeyframes.parse(.record(LoomRecord(tracks.merging(["duration": 0.5]) { $1 }))))
    }

    func testABubbleFliesInsideItsMovingRow() throws {
        let bubble = try frames(["x": [100, 130, 160], "y": [50, 30, 10], "width": [180, 150, 120], "height": [30, 35, 40]])
        let flight = try XCTUnwrap(LoomViewportFlight(bubble: bubble, row: frames(["x": [-60, -30, 0], "y": [80, 40, 0]])))
        let path = flight.frames(resting: resting, rowCenter: rowCenter, bubble: .init(translation: CGPoint(x: 160, y: 10), mirrored: false),
                                 row: .init(translation: .zero, mirrored: false))
        XCTAssertEqual(path, [CGRect(x: 40, y: 330, width: 180, height: 30), CGRect(x: 100, y: 270, width: 150, height: 35), resting])
    }

    func testARowScalesAroundItsCenterAndAShortTrackKeepsItsLastValue() throws {
        let flight = try XCTUnwrap(LoomViewportFlight(bubble: nil, row: frames(["scaleX": [0.5, 1, 1], "scaleY": [0, 1]])))
        XCTAssertEqual(flight.count, 3)
        let path = flight.frames(resting: resting, rowCenter: rowCenter, bubble: nil, row: .init(translation: .zero, mirrored: false))
        XCTAssertEqual(path[0].minX, 155, accuracy: 1e-9)
        XCTAssertEqual(path[0].width, 60, accuracy: 1e-9)
        XCTAssertEqual(path[0].height, 0.4, accuracy: 1e-9)
        XCTAssertEqual(path[0].minY, 229.8, accuracy: 1e-9)
        XCTAssertEqual(path[2], resting)
    }

    func testAMirroredLayerMovesTheOtherWay() throws {
        let flight = try XCTUnwrap(LoomViewportFlight(bubble: frames(["x": [30, 0]]), row: frames(["x": [20, 0]])))
        let still = LoomViewportFlight.Pose(translation: .zero, mirrored: false), mirrored = LoomViewportFlight.Pose(translation: .zero, mirrored: true)
        XCTAssertEqual(flight.frames(resting: resting, rowCenter: rowCenter, bubble: still, row: still)[0].minX, 210)
        XCTAssertEqual(flight.frames(resting: resting, rowCenter: rowCenter, bubble: mirrored, row: still)[0].minX, 150)
        XCTAssertEqual(flight.frames(resting: resting, rowCenter: rowCenter, bubble: still, row: mirrored)[0].minX, 170)
    }

    func testAFlightNeedsTwoFramesAndLandsAfterItsDelay() throws {
        XCTAssertNil(LoomViewportFlight(bubble: nil, row: nil))
        XCTAssertNil(try LoomViewportFlight(bubble: frames(["opacity": [0, 1]]), row: nil))
        var timed = try frames(["x": [0, 1]])
        XCTAssertNil(LoomViewportFlight.landing(timed, maximumDuration: 10))
        (timed.since, timed.delay) = (40, 0.25)
        XCTAssertEqual(LoomViewportFlight.landing(timed, maximumDuration: 10), 40.75)
        XCTAssertEqual(LoomViewportFlight.landing(timed, maximumDuration: 0.1) ?? 0, 40.2, accuracy: 1e-9)
    }

    func testThePictureShowsThePartUnderTheLayer() {
        let picture = CGRect(x: 0, y: 100, width: 200, height: 400), layer = CGRect(x: 50, y: 200, width: 100, height: 100)
        XCTAssertEqual(LoomViewportFlight.contentsRect(layerRect: layer, attached: picture, contentsFlipped: true), CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.25))
        XCTAssertEqual(LoomViewportFlight.contentsRect(layerRect: layer, attached: picture, contentsFlipped: false), CGRect(x: 0.25, y: 0.5, width: 0.5, height: 0.25))
    }
}
