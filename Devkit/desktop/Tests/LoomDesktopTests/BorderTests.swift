@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class BorderTests: XCTestCase {
    private func shot(_ dash: [Double]) throws -> Data {
        let pattern = dash.map { String($0) }.joined(separator: ", ")
        return try shotSource("Rect().fill(\"#ffffff\").frame(width: 120, height: 50).cornerRadius(16).border(\"#000000\", 1.5, dash: [\(pattern)])")
    }

    private func shotSource(_ source: String) throws -> Data {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 120, height: 50), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["dash.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testZeroDashIntervalsRenderLikeContinuousIntervals() throws {
        XCTAssertEqual(try shot([6, 0, 4, 8]), try shot([10, 8]))
        XCTAssertEqual(try shot([6, 4, 0, 4]), try shot([6, 8]))
    }

    func testZeroDashIntervalsCollapseWithoutLosingTheirPlaces() {
        XCTAssertEqual(Canvas.collapsedDashes([6, 0, 4, 8]), [10, 8])
        XCTAssertEqual(Canvas.collapsedDashes([6, 4, 0, 4]), [6, 8])
        XCTAssertEqual(Canvas.collapsedDashes([6, 4, 2, 0]), [6, 4, 2, 0])
        XCTAssertEqual(Canvas.collapsedDashes([6, 4, 0]), [6, 10, 4, 0])
        XCTAssertEqual(Canvas.collapsedDashes([0, 4, 6, 2]), [0, 4, 6, 2])
        XCTAssertEqual(Canvas.collapsedDashes([6, 0, 4, 0]), [10, 0])
        XCTAssertEqual(Canvas.collapsedDashes([6, 4, 2, 8]), [6, 4, 2, 8])
    }

    func testDashPhaseStartsInsideThePatternAndKeepsItsCycle() {
        XCTAssertEqual(Canvas.dashes([4, 2], phase: 1), [3, 2, 1, 0])
        XCTAssertEqual(Canvas.dashes([4, 2], phase: 4), [0, 2, 4, 0])
        XCTAssertEqual(Canvas.dashes([4, 2], phase: 5), [0, 1, 4, 1])
        XCTAssertEqual(Canvas.dashes([4, 2], phase: -1), [0, 1, 4, 1])
        XCTAssertEqual(Canvas.dashes([6, 0, 4, 8], phase: 7), [3, 8, 7, 0])
        XCTAssertEqual(Canvas.dashes([4, 2], phase: 0), [4, 2])
        XCTAssertEqual(Canvas.dashes([0, 4], phase: 2), [0, 4])
        XCTAssertEqual(Canvas.dashes([6, 0], phase: 2), [6, 0])
    }

    func testDashPhaseRepeatsWithThePatternCycle() throws {
        func phased(_ phase: Int) throws -> Data {
            try shotSource("Rect().fill(\"#ffffff\").frame(width: 120, height: 50).cornerRadius(16).border(\"#000000\", 1.5, dash: [pattern: [8, 4], phase: \(phase)])")
        }
        XCTAssertEqual(try phased(0), try phased(12))
        XCTAssertEqual(try phased(1), try phased(13))
        XCTAssertEqual(try phased(-2), try phased(10))
        XCTAssertNotEqual(try phased(0), try phased(1))
    }

}
