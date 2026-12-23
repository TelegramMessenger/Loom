import XCTest
@testable import LoomUI

final class RadialProgressModelTests: XCTestCase {
    func testGlyphNamesMatchTheHostStates() {
        XCTAssertEqual(RadialGlyph("download", icon: ""), .remote)
        XCTAssertEqual(RadialGlyph("cancel", icon: ""), .fetching)
        XCTAssertEqual(RadialGlyph("done", icon: ""), .success)
        XCTAssertEqual(RadialGlyph("icon", icon: "pause"), .icon("pause"))
        XCTAssertEqual(RadialGlyph("unknown", icon: "pause"), .none)
    }

    func testRemoteToFetchingUsesThePortableFlowAndSettlesOnTheTargetProgress() {
        var model = RadialProgressModel()
        model.set(RadialState(glyph: .remote, progress: 0, force: false), animated: false, at: 0, reduceMotion: false)
        model.set(RadialState(glyph: .fetching, progress: 0.4, force: false), animated: true, at: 1, reduceMotion: false)
        XCTAssertNotNil(model.flowTrack)
        XCTAssertNotNil(model.morphTrack)
        XCTAssertTrue(model.isAnimating)
        model.advance(to: 1.1)
        let frame = RadialFrame(model, at: 1.1, reduceMotion: false)
        XCTAssertNotNil(frame.flow)
        model.advance(to: 3)
        XCTAssertFalse(model.isAnimating)
        XCTAssertEqual(model.ring.displayedProgress, 0.4, accuracy: 0.0001)
        XCTAssertEqual(model.ring.alpha, 1, accuracy: 0.0001)
        XCTAssertTrue(model.rotating)
    }

    func testFetchingToRemoteFinishesTheRingAndRotationWithoutAHost() {
        var model = RadialProgressModel()
        model.set(RadialState(glyph: .fetching, progress: 0.7, force: false), animated: false, at: 0, reduceMotion: false)
        XCTAssertTrue(model.rotating)
        model.set(RadialState(glyph: .remote, progress: 0, force: false), animated: true, at: 1, reduceMotion: false)
        model.advance(to: 2)
        XCTAssertEqual(model.ring.alpha, 0, accuracy: 0.0001)
        XCTAssertEqual(model.ring.displayedProgress, 0, accuracy: 0.0001)
        XCTAssertFalse(model.rotating)
        XCTAssertFalse(model.isAnimating)
    }

    func testFlowPathGeometryIsSharedWithTheRenderer() {
        let center = RadialProgressModel().ringCenter
        let radius = RadialProgressModel().ringRadius
        let path = RadialProgressFlowCache.path(diameter: 40, center: center, radius: radius)
        XCTAssertEqual(path.diameter, 40)
        XCTAssertEqual(path.radius, radius, accuracy: 0.0001)
        XCTAssertGreaterThan(path.total, path.entryDistance)
        XCTAssertGreaterThan(path.entryDistance, path.stemLength)
    }
}
