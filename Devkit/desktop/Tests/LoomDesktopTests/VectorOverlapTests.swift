@testable import LoomDesktop
import LoomCompiler
import XCTest

final class VectorOverlapTests: XCTestCase {
    func testFadedGridAndTransformedOverlap() throws {
        let grid = (0..<364).map { i in
            "<rect x='\(i / 7 * 12)' y='\(i % 7 * 12)' width='9' height='9'/>"
        }.joined()
        func needsPicture(_ tail: String, opacity: Double = 0.5) throws -> Bool {
            let svg = "<svg viewBox='0 0 640 86'><g opacity='\(opacity)'>\(grid)\(tail)</g></svg>"
            return try LoomSVG.compile(svg, limits: .untrusted).vector.content.needsPicture(at: .init(), tinted: false)
        }
        let overlap = "<g transform='translate(120 12)'><rect width='4' height='4'/></g>"
        XCTAssertFalse(try needsPicture(""))
        XCTAssertTrue(try needsPicture(overlap))
        XCTAssertFalse(try needsPicture(overlap, opacity: 1))
    }

    func testBlocksPreserveFoundationIntersectionSemantics() {
        // The hull spans -100 to 0.1. Storing that span as a CGRect and
        // recomputing its maxX could round the right edge down.
        let first = CGRect(x: 0, y: 0, width: 0.1, height: 1)
        let rest = (0..<63).map { CGRect(x: -100, y: 4 * $0, width: 1, height: 1) }
        let corner = CGRect(x: first.maxX, y: first.maxY, width: 0, height: 0)
        let boxes = [first] + rest + [corner, .null, corner, rest[31], rest[62]]
        var areas = VectorPaintAreas(), reference: [CGRect] = []
        for box in boxes {
            let expected = reference.contains(where: box.intersects)
            XCTAssertEqual(areas.intersectsPreviousOrAppend(box), expected, "\(box)")
            if !expected { reference.append(box) }
        }
    }
}
