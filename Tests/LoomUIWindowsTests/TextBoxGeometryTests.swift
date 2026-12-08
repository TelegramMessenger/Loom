import Foundation
import XCTest
import LoomGeometry
@testable import LoomUICore
@testable import LoomUIWindows

final class TextBoxGeometryTests: XCTestCase {
    private let origins = [CGPoint(x: 10, y: 30), CGPoint(x: 10, y: 60)]

    private func lines() -> [LoomTextLine] {
        let courier = LoomDirectWriteFont(name: "Courier New", size: 10)!
        let shaper = LoomTextShaper(runs: [LoomTextRun(text: "hello world foo", style: LoomTextStyle(font: courier))])
        return [shaper.line(from: 0, count: 6), shaper.line(from: 6, count: 9)]
    }

    func testARangeAcrossLinesGetsARectOnEach() {
        let lines = lines()
        let rects = LoomTextGeometry.rects(for: [NSRange(location: 3, length: 6)], lines: lines, origins: origins, lineHeight: 24)
        XCTAssertEqual(rects.count, 2)
        guard rects.count == 2 else { return }
        XCTAssertEqual(rects[0].minX, 10 + lines[0].offset(at: 3), accuracy: 1e-9)
        XCTAssertEqual(rects[0].width, lines[0].offset(at: 6) - lines[0].offset(at: 3), accuracy: 1e-9)
        XCTAssertEqual(rects[0].minY, 30 - 24 + 2, accuracy: 1e-9)
        XCTAssertEqual(rects[1].minX, 10 + lines[1].offset(at: 6), accuracy: 1e-9)
        XCTAssertEqual(rects[1].width, lines[1].offset(at: 9) - lines[1].offset(at: 6), accuracy: 1e-9)
        XCTAssertEqual(rects[1].minY, 60 - 24 + 2, accuracy: 1e-9)
    }

    func testALinkIsFoundOnlyOverItsText() {
        let lines = lines()
        let links = [(range: NSRange(location: 6, length: 5), target: "world")]
        let x = 10 + (lines[1].offset(at: 6) + lines[1].offset(at: 11)) / 2
        XCTAssertEqual(LoomTextGeometry.link(at: CGPoint(x: x, y: 60), in: links, lines: lines, origins: origins), "world")
        XCTAssertNil(LoomTextGeometry.link(at: CGPoint(x: 10 + lines[1].offset(at: 13), y: 60), in: links, lines: lines, origins: origins))
        XCTAssertNil(LoomTextGeometry.link(at: CGPoint(x: x, y: 60 - lines[1].metrics.ascent - 1), in: links, lines: lines, origins: origins))
        XCTAssertNil(LoomTextGeometry.link(at: CGPoint(x: x, y: 30), in: links, lines: lines, origins: origins))
    }

    func testABlockCoversEachLinesPartPadded() {
        let lines = lines()
        let metrics = lines[0].metrics
        let rects = LoomTextGeometry.blockRects(NSRange(location: 3, length: 6), ascent: metrics.ascent, descent: metrics.descent, lines: lines, origins: origins)
        XCTAssertEqual(rects.count, 2)
        guard rects.count == 2 else { return }
        XCTAssertEqual(rects[0].minX, 10 + lines[0].offset(at: 3) - LoomTextGeometry.blockPad, accuracy: 1e-9)
        XCTAssertEqual(rects[1].minX, 10 + lines[1].offset(at: 6) - LoomTextGeometry.blockPad, accuracy: 1e-9)
        XCTAssertEqual(rects[0].height, floor(metrics.ascent + metrics.descent) + LoomTextGeometry.blockPad, accuracy: 1e-9)
        XCTAssertEqual(rects[0].width, rects[1].width, accuracy: 1e-9)
    }

    func testAnEmbeddedRangeSitsOnItsLine() {
        let lines = lines()
        let rects = LoomTextGeometry.embeddedRects([NSRange(location: 8, length: 1), NSRange(location: 2, length: 1)], lines: lines, origins: origins)
        let second = try? XCTUnwrap(rects[0])
        let first = try? XCTUnwrap(rects[1])
        XCTAssertNotNil(second)
        XCTAssertNotNil(first)
        guard let first, let second else { return }
        XCTAssertGreaterThan(second.midY, first.midY)
        XCTAssertEqual(second.minY, 60 + floor(-lines[1].metrics.ascent) - 2, accuracy: 1)
        XCTAssertEqual(Int(first.width - 4) % 2, 0)
    }
}
