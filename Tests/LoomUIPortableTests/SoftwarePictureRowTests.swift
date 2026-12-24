import Foundation
import XCTest
@testable import LoomUI

final class SoftwarePictureRowTests: XCTestCase {
    func testLevelsRoundLikeTheStandardLibrary() {
        for step in -40...8240 {
            let value = Double(step) / 32
            for near in [value.nextDown, value, value.nextUp] { XCTAssertEqual(Double(LoomPixelGrid.level(near)), max(0, min(255, near.rounded()))) }
            XCTAssertEqual(Float(LoomPixelGrid.level(Float(value))), max(0, min(255, Float(value).rounded())))
        }
    }

    func testRowsOfAnEllipseCountTheSamplesOfEveryPixel() throws {
        let rect = CGRect(x: 1.5, y: 2, width: 17, height: 11)
        let coverage = try XCTUnwrap(LoomShapeCoverage(.ellipse(rect), transform: CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: 0, ty: 0)))
        let columns = coverage.columns(in: 24)
        var row = coverage.row(over: columns)
        for y in coverage.rows(in: 16) {
            coverage.fill(&row, columns: columns, y: y)
            for (index, x) in columns.enumerated() {
                func holds(_ dx: Double, _ dy: Double) -> Bool {
                    let across = (Double(x) + dx - 10) / 8.5, down = (Double(y) + dy - 7.5) / 5.5
                    return across * across + down * down <= 1
                }
                var hits = 0
                for part in 0..<64 where holds((Double(part % 8) + 0.5) / 8, (Double(part / 8) + 0.5) / 8) { hits += 1 }
                let isInside = holds(0, 0) && holds(1, 0) && holds(0, 1) && holds(1, 1)
                XCTAssertEqual(row.values[index], isInside ? 1 : Float(hits) / 64, "\(x) \(y)")
            }
        }
    }

    func testRowsOfARectShareTheEdges() throws {
        let coverage = try XCTUnwrap(LoomShapeCoverage(.rect(CGRect(x: 1.25, y: 0.5, width: 2.5, height: 2)), transform: CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: 0, ty: 0)))
        let columns = coverage.columns(in: 8)
        var row = coverage.row(over: columns), rows: [[Float]] = []
        for y in coverage.rows(in: 8) {
            coverage.fill(&row, columns: columns, y: y)
            rows.append(row.values)
        }
        XCTAssertEqual(rows, [[0.375, 0.5, 0.375], [0.75, 1, 0.75], [0.375, 0.5, 0.375]])
    }

    func testAPictureAtItsOwnSizeKeepsItsPixels() {
        let pixels: [UInt8] = [10, 20, 30, 40, 200, 100, 50, 80, 0, 0, 0, 0, 255, 254, 253, 255]
        let grid = LoomPixelGrid(width: 2, height: 2, bytesPerRow: 8, pixels: pixels)
        let taps = (0..<2).map { LoomPixelTaps(at: Double($0) + 0.5, step: 1, count: 2, quality: .high) }
        XCTAssertEqual(grid.resampled(columns: taps, rows: taps).pixels, [10, 20, 30, 40, 80, 80, 50, 80, 0, 0, 0, 0, 255, 254, 253, 255])
    }
}
