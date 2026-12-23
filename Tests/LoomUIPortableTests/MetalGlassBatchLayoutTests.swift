@testable import LoomUI
import XCTest

final class MetalGlassBatchLayoutTests: XCTestCase {
    private typealias Layout = MetalGlassBatchLayout<String>

    private func add(_ name: String, _ canvas: CGRect, to layout: inout Layout, clip: CGRect = .infinite, apart: Bool = false) -> Bool {
        layout.add(name, canvas: canvas, origin: [Int(canvas.minX * 2), Int(canvas.minY * 2)], width: Int(canvas.width * 2), height: Int(canvas.height * 2),
                   clip: clip, scale: 2, apart: apart)
    }

    private func names(_ layout: Layout) -> [String] { layout.members.map(\.glass) }

    func testAGlassKnowsTheOnesBelowIt() {
        var layout = Layout()
        XCTAssertTrue(add("a", CGRect(x: 0, y: 0, width: 40, height: 40), to: &layout))
        XCTAssertTrue(add("b", CGRect(x: 100, y: 0, width: 40, height: 40), to: &layout))
        XCTAssertTrue(add("c", CGRect(x: 30, y: 0, width: 80, height: 40), to: &layout))
        XCTAssertEqual(names(layout), ["a", "b", "c"])
        XCTAssertEqual(layout.members.map(\.below), [[], [], [0, 1]])
        XCTAssertEqual(layout.members[1].origin, [200, 0])
        XCTAssertEqual([layout.members[1].width, layout.members[1].height], [80, 80])
    }

    func testContentUnderAGlassKeepsItOutTogetherWithTheGlassesAboveIt() {
        var layout = Layout()
        XCTAssertTrue(add("a", CGRect(x: 0, y: 0, width: 40, height: 40), to: &layout))
        layout.paint(CGRect(x: 60, y: 0, width: 10, height: 10), reach: 1, clip: .infinite)
        XCTAssertFalse(add("b", CGRect(x: 50, y: 0, width: 40, height: 40), to: &layout))
        XCTAssertFalse(add("c", CGRect(x: 80, y: 0, width: 40, height: 40), to: &layout))
        XCTAssertTrue(add("d", CGRect(x: 0, y: 60, width: 40, height: 40), to: &layout))
        XCTAssertEqual(names(layout), ["a", "d"])
    }

    func testReachAndClipDecideWhatContentTouches() {
        let glass = CGRect(x: 62, y: 0, width: 20, height: 20), content = CGRect(x: 50, y: 0, width: 10, height: 10)
        var near = Layout()
        near.paint(content, reach: 1, clip: .infinite)
        XCTAssertTrue(add("a", glass, to: &near))
        var far = Layout()
        far.paint(content, reach: 5, clip: .infinite)
        XCTAssertFalse(add("a", glass, to: &far))
        var clipped = Layout()
        clipped.paint(content, reach: 5, clip: CGRect(x: 0, y: 0, width: 60, height: 40))
        clipped.paint(content, reach: 5, clip: CGRect(x: 200, y: 0, width: 60, height: 40))
        XCTAssertTrue(add("a", glass, to: &clipped))
    }

    func testAGlassDrawnApartBlocksOnlyWhereItShows() {
        let glass = CGRect(x: 0, y: 0, width: 40, height: 40), above = CGRect(x: 20, y: 0, width: 40, height: 40)
        var layout = Layout()
        XCTAssertFalse(add("a", glass, to: &layout, apart: true))
        XCTAssertFalse(add("b", above, to: &layout))
        XCTAssertTrue(layout.members.isEmpty)
        var hidden = Layout()
        XCTAssertFalse(add("a", glass, to: &hidden, clip: CGRect(x: 300, y: 0, width: 10, height: 10), apart: true))
        XCTAssertTrue(add("b", above, to: &hidden))
    }

    func testClipsMustEndOnPixels() {
        XCTAssertNil(Layout.pixels(.infinite, scale: 2))
        XCTAssertEqual(Layout.pixels(.null, scale: 2), [0, 0, 0, 0])
        XCTAssertEqual(Layout.pixels(CGRect(x: 10, y: 5.5, width: 20, height: 10), scale: 2), [20, 11, 60, 31])
        XCTAssertNil(Layout.pixels(CGRect(x: 10.25, y: 5, width: 20, height: 10), scale: 2))
        XCTAssertNil(Layout.pixels(CGRect(x: 0, y: 0, width: 500_000, height: 10), scale: 2))
        var layout = Layout()
        let glass = CGRect(x: 0, y: 0, width: 40, height: 40)
        XCTAssertFalse(add("a", glass, to: &layout, clip: CGRect(x: 0, y: 0, width: 30.25, height: 40)))
        var whole = Layout()
        XCTAssertTrue(add("a", glass, to: &whole, clip: CGRect(x: 0, y: 0, width: 30, height: 40)))
        XCTAssertTrue(add("b", CGRect(x: 60, y: 0, width: 40, height: 40), to: &whole))
        XCTAssertEqual(whole.members.map(\.clip), [[0, 0, 60, 80], nil])
    }

    private func area(_ canvases: [CGRect], stale: Set<Int>) -> [Int]? {
        var layout = Layout(), capture = MetalGlassSharedCapture()
        for (i, canvas) in canvases.enumerated() { XCTAssertTrue(add("\(i)", canvas, to: &layout)) }
        for i in layout.members.indices { capture.add(i, of: layout, isStale: stale.contains(i)) }
        return capture.area
    }

    func testStaleGlassesShareOneCaptureWhenItIsNotMostlyEmpty() {
        let a = CGRect(x: 10, y: 10, width: 40, height: 40), b = CGRect(x: 60, y: 10, width: 40, height: 40), far = CGRect(x: 400, y: 10, width: 40, height: 40)
        XCTAssertEqual(area([a, b, far], stale: [0, 1]), [20, 20, 180, 80])
        XCTAssertNil(area([a, b, far], stale: [0]))
        XCTAssertNil(area([a, b, far], stale: [0, 2]))
        XCTAssertNil(area([a, b, far], stale: []))
        XCTAssertEqual(area([a, CGRect(x: 90, y: 10, width: 40, height: 40)], stale: [0, 1]), [20, 20, 240, 80])
        XCTAssertNil(area([a, CGRect(x: 91, y: 10, width: 40, height: 40)], stale: [0, 1]))
    }

    func testAGlassAboveAStaleOneIsDrawnAgain() {
        let a = CGRect(x: 0, y: 0, width: 40, height: 40), b = CGRect(x: 30, y: 0, width: 40, height: 40), c = CGRect(x: 60, y: 0, width: 40, height: 40)
        XCTAssertEqual(area([a, b, c], stale: [0]), [0, 0, 200, 80])
        XCTAssertEqual(area([a, b, c], stale: [1]), [60, 0, 140, 80])
        XCTAssertNil(area([a, b, c], stale: [2]))
    }

    func testCapturesStayWithinTheTextureLimit() {
        let a = CGRect(x: 0, y: 0, width: 2048, height: 10), b = CGRect(x: 2048, y: 0, width: 2048, height: 10), c = CGRect(x: 2048, y: 0, width: 2049, height: 10)
        XCTAssertEqual(area([a, b], stale: [0, 1]), [0, 0, 8192, 20])
        XCTAssertNil(area([a, c], stale: [0, 1]))
        XCTAssertNil(area([CGRect(x: 0, y: 0, width: 10, height: 2048), CGRect(x: 0, y: 2048, width: 10, height: 2049)], stale: [0, 1]))
    }

    func testAGlassBelowIsPlacedAndCutInTheCaptureAboveIt() throws {
        var layout = Layout()
        XCTAssertTrue(add("a", CGRect(x: 0, y: 0, width: 40, height: 40), to: &layout, clip: CGRect(x: 5, y: 5, width: 30, height: 100)))
        XCTAssertTrue(add("b", CGRect(x: 20, y: 10, width: 60, height: 20), to: &layout))
        let place = layout.placement(of: 0, drawnAt: [2, 4], in: 1)
        XCTAssertEqual(place, MetalGlassPlacement(x: -38, y: -16, clip: [-30, -10, 30, 190]))
        XCTAssertNil(layout.placement(of: 1, drawnAt: [40, 20], in: 0).clip)
        let cut = try XCTUnwrap(place.scissor(width: 80, height: 80, canvasWidth: 120, canvasHeight: 40))
        XCTAssertEqual([cut.x, cut.y, cut.width, cut.height], [0, 0, 30, 40])
        let open = try XCTUnwrap(MetalGlassPlacement(x: 10, y: 6, clip: nil).scissor(width: 80, height: 20, canvasWidth: 60, canvasHeight: 40))
        XCTAssertEqual([open.x, open.y, open.width, open.height], [10, 6, 50, 20])
        let inner = try XCTUnwrap(MetalGlassPlacement(x: 10, y: 6, clip: [20, 9, 45, 22]).scissor(width: 80, height: 80, canvasWidth: 60, canvasHeight: 40))
        XCTAssertEqual([inner.x, inner.y, inner.width, inner.height], [20, 9, 25, 13])
        XCTAssertNil(MetalGlassPlacement(x: 60, y: 0, clip: nil).scissor(width: 80, height: 20, canvasWidth: 60, canvasHeight: 40))
        XCTAssertNil(MetalGlassPlacement(x: 0, y: 0, clip: [10, 30, 40, 30]).scissor(width: 80, height: 80, canvasWidth: 60, canvasHeight: 40))
    }
}
