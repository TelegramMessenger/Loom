import XCTest
import LoomCore
@testable import LoomCompiler

final class SVGMarkerPathTests: XCTestCase {
    private func check(_ path: String, _ expected: [(Double, Double, Double)], skipping: Set<Int> = [], line: UInt = #line) throws {
        let svg = "<svg viewBox='0 0 32 32'><path d='M1 1L2 2'/><path d='\(path)'/></svg>"
        let content = try LoomSVG.compile(svg).vector.content
        let node = try XCTUnwrap(content.nodes.last)
        let vertices = content.markerVertices(node, skipping: skipping)
        XCTAssertEqual(vertices.count, expected.count, line: line)
        for (vertex, (x, y, degrees)) in zip(vertices, expected) {
            XCTAssertEqual(vertex.x, x, line: line)
            XCTAssertEqual(vertex.y, y, line: line)
            XCTAssertEqual(vertex.angle * 180 / .pi, degrees, accuracy: 1e-6, line: line)
        }
    }

    func testCloseAndPointLimitPreserveTheCompiledPrefix() {
        let prefix = PathSink(points: [8, 9], verbs: [VectorVerb.move.rawValue])
        var path = prefix
        let data = Array("!Zm1 2 3 4zt2 3 4 5!".utf8)
        let range = 1..<(data.count - 1)
        XCTAssertFalse(path.parse(bytes: data, range: range, maxPoints: 8))
        XCTAssertEqual(path.verbs, [VectorVerb.move, .move, .line, .close, .quad].map(\.rawValue))
        XCTAssertEqual(path.points, [8, 9, 1, 2, 4, 6, 1, 2, 3, 5])
        var full = prefix
        XCTAssertTrue(full.parse(bytes: data, range: range, maxPoints: 12))
        XCTAssertEqual(full.points, path.points + [5, 8, 7, 10])
    }

    func testTangentsSkipCoincidentControlPoints() throws {
        try check("M0 0Q0 10 10 10C10 10 10 20 20 20C20 30 30 30 30 30", [
            (0, 0, 90), (10, 10, 45), (20, 20, 45), (30, 30, 0)
        ])
    }

    func testClosedAndOpenSubpathsKeepTheirOwnDirections() throws {
        try check("M0 0H10V10ZV2M10 10l-2 2-2-2", [
            (0, 0, -67.5), (10, 0, 45), (10, 10, 157.5), (0, 0, -67.5),
            (0, 0, 90), (0, 2, 90), (10, 10, 135), (8, 12, 180), (6, 10, -135)
        ])
    }

    func testZeroLengthSegmentsBorrowDirectionsFromEachSide() throws {
        try check("M2 0v0v2h0h0h-2h0M4 4M5 5h0", [
            (2, 0, 90), (2, 0, 90), (2, 2, 90), (2, 2, 135), (2, 2, 180),
            (0, 2, 180), (0, 2, 180), (4, 4, 0), (5, 5, 0), (5, 5, 0)
        ])
    }

    func testSplitArcUsesOnlyItsOuterTangents() throws {
        try check("M0 5A5 5 0 0 1 10 5", [(0, 5, -90), (10, 5, 90)], skipping: [3])
    }
}
