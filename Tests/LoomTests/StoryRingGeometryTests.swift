import LoomCore
import XCTest

final class StoryRingGeometryTests: XCTestCase {
    private func ring(_ fields: [String: Value]) -> LoomStoryRing<UInt32> {
        LoomStoryRing(.record(fields), defaults: .init { $0 }, seen: nil) { _ in nil }
    }

    func testSegmentsShareOneStrokeAndStartAfterTheTopGap() throws {
        let model = ring(["count": .int(3), "unseen": .int(1)])
        let arcs = try XCTUnwrap(model.arcs(diameter: 64))
        XCTAssertEqual(arcs.radius, 31)
        XCTAssertEqual(arcs.seen, 0..<2)
        XCTAssertEqual(arcs.unseen, 2..<3)
        XCTAssertEqual(arcs.start(0), -.pi / 2 + 1.5 / 31, accuracy: 1e-12)
        XCTAssertEqual((arcs.start(1) - arcs.start(0) - arcs.angle) * arcs.radius, 3, accuracy: 1e-12)
        XCTAssertEqual(arcs.start(2) + arcs.angle, .pi * 1.5 - 1.5 / 31, accuracy: 1e-12)
        XCTAssertEqual(model.ringWidth, 2)
        XCTAssertEqual(ring(["count": .int(3), "unseen": .int(1), "active": .bool(false)]).ringWidth, 1)
    }

    func testShortArcsAndCloselySpacedStoriesUseOneOutline() {
        let many = ring(["count": .int(49)])
        XCTAssertNotNil(many.arcs(diameter: 120))
        XCTAssertNil(many.arcs(diameter: 20))
        XCTAssertNil(ring(["count": .int(50)]).arcs(diameter: 120))
        XCTAssertNil(ring(["count": .int(1)]).arcs(diameter: 120))
        XCTAssertNil(ring(["count": .int(2), "spacing": .double(0.66)]).arcs(diameter: 64))
        XCTAssertNotNil(ring(["count": .int(2), "spacing": .double(2.0 / 3)]).arcs(diameter: 64))
        let rounded = ring(["count": .int(3), "rounded": .bool(true)])
        XCTAssertNil(rounded.arcs(diameter: 64))
        XCTAssertEqual(rounded.corner(width: 64, height: 64), 21)
        let huge = ring(["count": .double(1e30), "unseen": .double(1e31)])
        XCTAssertEqual(huge.count, 1_000_000)
        XCTAssertEqual(huge.unseen, huge.count)
    }

    func testLiveWinsOverCloseFriendsAndUploadWinsOverLoading() {
        let model = ring(["count": .int(3), "unseen": .int(1), "close": .bool(true), "live": .bool(true)])
        XCTAssertNil(model.arcs(diameter: 64))
        XCTAssertEqual(model.activeColors, [0xFF3777, 0xFF2D55])
        let upload = ring(["loading": .bool(true), "upload": .double(-2)])
        XCTAssertEqual(upload.progressValue, 0.028)
        XCTAssertEqual(upload.progressWidth, 2)
        XCTAssertFalse(upload.drawing.showsProgress)
        var arcs = [(Double, Double)]()
        upload.progressArcs(elapsed: 0.5) { arcs.append(($0, $1)) }
        XCTAssertEqual(arcs.count, 1)
        XCTAssertEqual(arcs.first?.0 ?? 0, .pi / 2, accuracy: 1e-10)
        XCTAssertEqual(arcs.first?.1 ?? 0, 0.028 * 2 * .pi, accuracy: 1e-7)
    }

    func testLoaderOffsetsEachDashAndRepeatsWithoutDrift() {
        let model = ring(["count": .int(2), "loading": .bool(true)])
        func dashes(_ time: Double) -> [Double] {
            var result: [Double] = []
            model.progressArcs(elapsed: time) { _, sweep in result.append(sweep) }
            return result
        }
        let first = dashes(0)
        XCTAssertEqual(first.count, 30)
        XCTAssertEqual(first.first ?? 0, 0.0333 * 2 * .pi, accuracy: 1e-10)
        let atHold = dashes(1.25)
        XCTAssertEqual(atHold.first ?? 1, 0, accuracy: 1e-10)
        XCTAssertGreaterThan(atHold.last ?? 0, 0)
        for (lhs, rhs) in zip(atHold, dashes(21.25)) {
            XCTAssertEqual(lhs, rhs, accuracy: 1e-10)
        }
    }
}
