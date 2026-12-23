import XCTest
@testable import LoomUI

final class PieChartModelTests: XCTestCase {
    typealias Model = PieChartModel<Int, String, Int>

    func testCountsStartAtMeanAndRetargetFromShownValue() {
        let model = Model(items: [.init(id: "a", count: 10, color: 1), .init(id: "b", count: 30, color: 2)])
        var counts = model.counts(from: Model(), counting: [:], animated: false)
        XCTAssertEqual(model.shown(model.items[0], counting: counts), 20)
        model.stepCount(&counts)
        XCTAssertEqual(counts["a"]?.value, 19)
        XCTAssertEqual(counts["b"]?.value, 21)
        let next = Model(items: [.init(id: "b", count: 20, color: 2)])
        counts = next.counts(from: model, counting: counts, animated: true)
        XCTAssertEqual(counts, ["b": Model.Count(value: 21, time: 0)])
        next.stepCount(&counts)
        next.stepCount(&counts)
        XCTAssertTrue(counts.isEmpty)
        XCTAssertEqual(next.shown(next.items[0], counting: counts), 20)
    }

    func testHitAndTooltipUseVisibleSliceInRectangularBounds() {
        let model = Model(items: [.init(id: "a", count: 0, color: 1), .init(id: "b", count: 10, color: 2)])
        let size = CGSize(width: 300, height: 200)
        let range = LoomPieChartSimulation.SliceRange(id: "b", start: .pi / 4, end: 3 * .pi / 4)
        func slice(_ id: String) -> LoomPieChartSimulation.SliceRange? { id == "b" ? range : nil }
        let origin = PieChartLayout(size: size, strokeWidth: 1).tooltipOrigin(range)
        XCTAssertEqual(origin, CGPoint(x: 150, y: 172))
        XCTAssertEqual(model.item(at: origin, size: size, slice: slice), model.items.last)
        XCTAssertEqual(model.click(at: origin, size: size, slice: slice), "b")
        XCTAssertNil(model.click(at: CGPoint(x: 150, y: 100), size: size, slice: slice))
    }

    func testRadiusAndPercentageLabels() {
        let layout = PieChartLayout(size: CGSize(width: 300, height: 200), strokeWidth: 1)
        XCTAssertEqual(layout.radius(1, visibleCount: 2, hover: [0, 0, 0, 1], frame: 1, count: 2), 86)
        let r = layout.radius(0, visibleCount: 1, hover: [1], frame: 0, count: 1)
        XCTAssertEqual(r, 91)
        let (font, point) = layout.label(0, r)
        XCTAssertEqual(font, 11)
        XCTAssertEqual(point.x, 167.228, accuracy: 0.001)
        XCTAssertEqual(point.y, 100)
        XCTAssertNil(layout.percentage(3, total: 100))
        XCTAssertEqual(layout.percentage(4, total: 100), "4%")
        XCTAssertEqual(layout.percentage(1, total: 3), "33%")
        XCTAssertNil(layout.percentage(3, total: 3))
    }

    func testParticleFramesSpanOneCycle() throws {
        XCTAssertEqual(PieChartParticles.tracks.count * PieChartParticles.instances, PieChartParticles.count)
        let track = try XCTUnwrap(PieChartParticles.tracks.first)
        var last = 0.0
        var frames = 0
        let duration = track.frames { life, start, end, from, to in
            XCTAssertEqual(start, CGPoint(x: 142, y: 100))
            XCTAssertEqual(end, CGPoint(x: 210, y: 100))
            XCTAssertEqual(life.duration * Double(life.velocity), 68, accuracy: 1e-8)
            XCTAssertEqual(from, last)
            XCTAssertGreaterThan(to, from)
            last = to
            frames += 1
        }
        XCTAssertEqual(frames, PieChartParticles.lives)
        XCTAssertEqual(last, 1)
        XCTAssertGreaterThan(duration, 0)
    }
}
