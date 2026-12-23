@testable import LoomDesktop
import LoomCompiler
import XCTest

final class ClippedGradientShotTests: XCTestCase {
    private func shot(_ source: String) throws -> Data {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 100, height: 100), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["gradient.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testARoundedClipCutsATallGradientWithoutSqueezingIt() throws {
        let clipped = try shot("""
        ZStack {
            Rect().gradient(colors: ["#ff0000", "#0000ff"], start: [0, 0], end: [0, 1]).frame(width: 100, height: 200)
        }.frame(width: 100, height: 100).cornerRadius(20).clip()
        """)
        let expected = try shot("""
        ZStack {
            Rect().gradient(colors: ["#ff0000", "#0000ff"], start: [0, 0], end: [0, 2]).frame(width: 100, height: 100)
        }.frame(width: 100, height: 100).cornerRadius(20).clip()
        """)
        XCTAssertEqual(clipped, expected)
    }
}
