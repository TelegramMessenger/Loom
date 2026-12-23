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
}
