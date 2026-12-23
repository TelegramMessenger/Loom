import Foundation
import XCTest
import LoomCore
@testable import LoomUI

final class TextAtlasPlanTests: XCTestCase {
    private struct Run: LoomClusteredRun {
        let characterRange: NSRange
        let stringIndices: [Int]

        init(_ location: Int, _ indices: [Int]) {
            characterRange = NSRange(location: location, length: indices.count)
            stringIndices = indices
        }
    }

    private let runs = [[Run(0, [0, 1]), Run(2, [2, 3])], [Run(4, [4, 5])]]

    private func plan(range: NSRange? = nil, limit: Int = 100, side: Int = 4096, smooth: Bool = false,
                      ink: CGRect = CGRect(x: 1, y: -2, width: 5, height: 10)) -> LoomTextAtlasPlan<Run>? {
        LoomTextAtlasPlan(lines: [NSRange(location: 0, length: 4), NSRange(location: 4, length: 2)],
                          origins: [CGPoint(x: 0, y: 12), CGPoint(x: 3, y: 32)], text: "abcdef", range: range, at: CGPoint(x: 10, y: 20),
                          scale: 2, smooth: smooth, limit: limit, side: side,
                          runs: { self.runs[$0] }, style: { $0.characterRange.location }, bounds: { _, _ in ink })
    }

    func testARangeKeepsOnlyItsOwnClusters() throws {
        let part = try XCTUnwrap(plan(range: NSRange(location: 3, length: 2)))
        XCTAssertEqual(part.glyphs.map(\.location), [3, 4])
        XCTAssertEqual(part.glyphs.map(\.line), [0, 1])
        XCTAssertEqual(part.glyphs.map(\.style), [2, 4])
        XCTAssertEqual(part.clusters.map(\.glyphs), [1 ..< 2, 0 ..< 1])
    }

    func testGlyphFramesHoldTheInkFromTheLineBaselineAndTheSheetCellsMatchThem() throws {
        let all = try XCTUnwrap(plan())
        XCTAssertEqual(all.glyphs.count, 6)
        XCTAssertEqual(all.glyphs[0].ink, CGPoint(x: 11, y: 24))
        XCTAssertEqual(all.glyphs[0].frame, CGRect(x: 10, y: 23, width: 7, height: 12))
        XCTAssertEqual(all.glyphs[4].ink, CGPoint(x: 14, y: 44))
        for (cluster, glyph) in zip(all.clusters, all.glyphs) {
            XCTAssertEqual(glyph.cell.minX * CGFloat(all.width), cluster.clip.minX, accuracy: 0.001)
            XCTAssertEqual(glyph.cell.maxY * CGFloat(all.height), cluster.clip.maxY, accuracy: 0.001)
            XCTAssertEqual(cluster.shift.x + glyph.frame.minX * 2, cluster.clip.minX)
            XCTAssertEqual(cluster.shift.y + glyph.frame.minY * 2, cluster.clip.minY)
        }
        XCTAssertEqual(try XCTUnwrap(plan(smooth: true)).glyphs[0].frame, CGRect(x: 9.5, y: 22.5, width: 8, height: 13))
    }

    func testTooManyClustersOrTooLargeASheetFailButNoInkIsEmpty() {
        XCTAssertNotNil(plan(limit: 6))
        XCTAssertNil(plan(limit: 5))
        XCTAssertNil(plan(side: 20))
        XCTAssertEqual(plan(ink: .null)?.clusters.count, 0)
        XCTAssertEqual(plan(ink: CGRect(x: 0, y: 0, width: 0, height: 4))?.clusters.count, 0)
    }
}
