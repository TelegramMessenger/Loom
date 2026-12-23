@testable import LoomDesktop
import LoomCompiler
import XCTest

final class BorderShotTests: XCTestCase {
    private func shot(_ source: String) throws -> Data {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 120, height: 50), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["border.loom", "--scale", "1", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testTranslucentSidesPaintEachCornerOnce() throws {
        let box = "Rect().fill(\"#ffffff\").frame(width: 120, height: 50)"
        func sides(_ values: String) throws -> Data {
            try shot(box + ".border(\"#000000\", opacity: 0.5, \(values))")
        }
        let frame = try sides("top: 8, bottom: 8, leading: 8, trailing: 8")
        XCTAssertEqual(frame, try shot(box + ".border(\"#000000\", 8, opacity: 0.5)"))
        let filled = try sides("top: 50")
        XCTAssertEqual(try sides("top: 34, bottom: 36, leading: 80, trailing: 80"), filled)
        XCTAssertEqual(try sides("leading: 80, trailing: 80"), filled)
        XCTAssertNotEqual(frame, filled)
    }

    func testThickSidesStayInsideTheFrame() throws {
        func tile(_ top: Int) throws -> Data {
            try shot("ZStack { Rect().fill(\"#ffffff\").frame(width: 60, height: 18).border(\"#ff0000\", top: \(top)) }.fillWidth().fillHeight()")
        }
        XCTAssertEqual(try tile(42), try tile(18))
        XCTAssertNotEqual(try tile(9), try tile(18))
    }

    func testZeroLengthIntervalsPreserveDashAndGapParity() throws {
        let box = "Rect().fill(\"#ffffff\").frame(width: 120, height: 50).cornerRadius(16)"
        func border(_ pattern: String) throws -> Data {
            try shot(box + ".border(\"#000000\", 1.5, dash: \(pattern))")
        }
        XCTAssertEqual(try border("[6, 0, 4, 8]"), try border("[10, 8]"))
        XCTAssertEqual(try border("[6, 4, 0, 4]"), try border("[6, 8]"))
        XCTAssertEqual(try border("[6, 0]"), try shot(box + ".border(\"#000000\", 1.5)"))
        XCTAssertEqual(try border("[0, 4]"), try shot(box))
        XCTAssertEqual(try border("[6, 0, 4]"), try border("[10, 10]"))
        XCTAssertNotEqual(try border("[10, 8]"), try border("[6, 4, 8]"))
    }
}
