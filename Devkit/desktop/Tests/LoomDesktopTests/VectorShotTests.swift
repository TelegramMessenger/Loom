@testable import LoomDesktop
import LoomCompiler
import XCTest

final class VectorShotTests: XCTestCase {
    private func shot(_ body: String) throws -> Data {
        try render("Svg(\"\"\"<svg viewBox=\"0 0 100 100\">\(body)</svg>\"\"\").frame(width: 100, height: 100)")
    }

    private func render(_ source: String) throws -> Data {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 100, height: 100), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["vector.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testAQuadraticCurveAfterCloseStartsAtTheSubpathStart() throws {
        let implicit = try shot("<path d='M20 10 L80 10 L80 50 Z Q50 90 20 90 Z' fill='#ff0000'/>")
        let explicit = try shot("<path d='M20 10 L80 10 L80 50 Z M20 10 Q50 90 20 90 Z' fill='#ff0000'/>")
        let triangle = try shot("<path d='M20 10 L80 10 L80 50 Z' fill='#ff0000'/>")
        XCTAssertEqual(implicit, explicit)
        XCTAssertNotEqual(implicit, triangle)
    }

    func testAnEmptyClipPathHidesWhatItClips() throws {
        let kept = "<rect x='60' y='60' width='20' height='20' fill='#0000ff'/>"
        let expected = try shot(kept)
        for units in ["userSpaceOnUse", "objectBoundingBox"] {
            let empty = "<defs><clipPath id='c' clipPathUnits='\(units)'></clipPath></defs>"
            XCTAssertEqual(try shot(empty + "<rect width='40' height='40' fill='#ff0000' clip-path='url(#c)'/>" + kept), expected)
            XCTAssertEqual(try shot(empty + "<g clip-path='url(#c)'><rect width='40' height='40' fill='#ff0000'/><circle cx='30' cy='30' r='20'/></g>" + kept), expected)
        }
        let round = "<defs><clipPath id='c'></clipPath><clipPath id='r'><circle cx='20' cy='20' r='15'/></clipPath></defs>"
        XCTAssertEqual(try shot(round + "<g clip-path='url(#r)'><rect width='40' height='40' fill='#ff0000' clip-path='url(#c)'/></g>" + kept), expected)
        XCTAssertEqual(try shot(round + "<g clip-path='url(#r)'><g clip-path='url(#c)'><rect width='40' height='40' fill='#ff0000'/></g></g>" + kept), expected)
        XCTAssertNotEqual(try shot("<rect width='40' height='40' fill='#ff0000'/>" + kept), expected)
    }

    func testAnEmptyGroupWithAnEmptyClipKeepsTheRoundEdge() throws {
        let clips = "<defs><g id='e'></g><clipPath id='c'></clipPath><clipPath id='r'><circle cx='50' cy='50' r='40'/></clipPath></defs>"
        let filled = "<rect width='100' height='100' fill='#0000ff'/>"
        let round = try shot(clips + "<g clip-path='url(#r)'>\(filled)</g>")
        XCTAssertEqual(try shot(clips + "<g clip-path='url(#r)'><use href='#e' clip-path='url(#c)'/>\(filled)</g>"), round)
        XCTAssertNotEqual(try shot("<rect x='10' y='10' width='80' height='80' fill='#0000ff'/>"), round)
    }

    func testSvgMiterLimitChangesAnAcuteStrokeJoin() throws {
        func angle(_ options: String) throws -> Data {
            try shot("<path d='M10 85 L50 15 L90 85' fill='none' stroke='#000000' stroke-width='10' stroke-linejoin='miter' \(options)/>")
        }
        XCTAssertNotEqual(try angle("stroke-miterlimit='1'"), try angle("stroke-miterlimit='4'"))
        XCTAssertEqual(try angle("stroke-miterlimit='1'"), try shot("<path d='M10 85 L50 15 L90 85' fill='none' stroke='#000000' stroke-width='10' stroke-linejoin='bevel'/>"))
    }

    func testSvgDashOffsetRepeatsWithThePatternCycle() throws {
        func line(_ offset: Int) throws -> Data {
            try shot("<path d='M5 50 H95' fill='none' stroke='#000000' stroke-width='4' stroke-dasharray='12 6' stroke-dashoffset='\(offset)'/>")
        }
        XCTAssertEqual(try line(0), try line(18))
        XCTAssertEqual(try line(2), try line(20))
        XCTAssertEqual(try line(-4), try line(14))
        XCTAssertNotEqual(try line(0), try line(2))
    }

    func testACurvedPathFillsItsFrame() throws {
        func drawn(_ modifier: String) throws -> Data {
            try render("ZStack { Path(\"M0 0 Q50 100 100 0 Z\").fill(.red)\(modifier).frame(width: 100, height: 50) }")
        }
        XCTAssertEqual(try drawn(""), try drawn(".contentMode(\"original\")"))
    }
}
