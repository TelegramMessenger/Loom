@testable import LoomDesktop
import LoomCompiler
import XCTest

final class GradientStopTests: XCTestCase {
    private func shot(_ gradient: String) throws -> Data {
        let source = "ZStack { Rect().\(gradient).frame(width: 80, height: 60).cornerRadius(12) }.fillWidth().fillHeight()"
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 100, height: 100), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["gradient.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testADiagonalBandOfLightIsDrawn() throws {
        let nothing = try shot("fill(\"clear\")")
        XCTAssertNotEqual(try shot("gradient(colors: [\"#ff000000\", \"#ff0000\", \"#ff000000\"], start: [0, 0], end: [1, 1])"), nothing)
        XCTAssertEqual(try shot("gradient(colors: [\"#ff000000\", \"#ff000000\", \"#ff000000\"], start: [0, 0], end: [1, 1])"), nothing)
    }

    func testABandOfLightIsDrawnOnATurnedView() throws {
        for angle in [45, 90] {
            func band(_ middle: String) throws -> Data { try shot("gradient(colors: [\"#ff000000\", \"\(middle)\", \"#ff000000\"], angle: \(angle)).rotation(20)") }
            XCTAssertNotEqual(try band("#ff0000"), try band("#ff000000"))
        }
    }

    func testAFadingGradientKeepsItsMiddleColor() throws {
        let three = try shot("gradient(colors: [\"#ff0000\", \"#00ff00\", \"#0000ff\"], angle: 45).opacity(0.5)")
        XCTAssertNotEqual(three, try shot("gradient(colors: [\"#ff0000\", \"#0000ff\"], angle: 45).opacity(0.5)"))
    }
}
