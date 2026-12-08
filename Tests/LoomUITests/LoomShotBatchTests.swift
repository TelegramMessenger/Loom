import Foundation
import LoomTools
import XCTest

final class LoomShotBatchTests: XCTestCase {
    func testBatchRejectsAnExplicitScenarioThatSharesADarkOutput() throws {
        let folder = try makeWorkspace(scenarios: """
        {
          "width": 100,
          "height": 60,
          "scenarios": {
            "checkout": {"state": {"title": "Checkout"}},
            "checkout-dark": {"theme": "dark", "state": {"title": "Alternate"}}
          }
        }
        """)
        let output = folder.appendingPathComponent("shots")
        let path = output.appendingPathComponent("receipt-checkout-dark.png")
        let existing = Data("previous batch".utf8)
        try existing.write(to: path)

        let result = LoomDeveloperCommand(currentDirectory: folder).run(["shot", "receipt.loom", "--all", "shots", "--json"])

        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.payload["error"] as? String, result.message)
        XCTAssertTrue(result.message.contains("receipt-checkout-dark.png"))
        XCTAssertTrue(result.message.contains(#"scenario "checkout" (dark)"#))
        XCTAssertTrue(result.message.contains(#"scenario "checkout-dark" (dark)"#))
        XCTAssertEqual(try Data(contentsOf: path), existing)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: output.path), ["receipt-checkout-dark.png"])
    }

    func testBatchUsesTheOutputVolumeCaseSensitivity() throws {
        let folder = try makeWorkspace(scenarios: """
        {
          "width": 100,
          "height": 60,
          "scenarios": {
            "STRASSE": {"theme": "dark"},
            "Straße": {"theme": "dark"}
          }
        }
        """)
        let output = folder.appendingPathComponent("shots")
        let volume = try output.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
        let volumeIsCaseSensitive = try XCTUnwrap(volume.volumeSupportsCaseSensitiveNames)
        let result = LoomDeveloperCommand(currentDirectory: folder).run(["shot", "receipt.loom", "--all", "shots", "--json"])
        let files = try FileManager.default.contentsOfDirectory(atPath: output.path)

        if volumeIsCaseSensitive {
            XCTAssertTrue(result.ok, result.message)
            XCTAssertTrue(files.contains("receipt-STRASSE.png"))
            XCTAssertTrue(files.contains("receipt-Straße.png"))
        } else {
            XCTAssertFalse(result.ok)
            XCTAssertTrue(result.message.contains(#"scenario "STRASSE" (dark)"#))
            XCTAssertTrue(result.message.contains(#"scenario "Straße" (dark)"#))
            XCTAssertTrue(files.isEmpty)
        }
    }

    private func makeWorkspace(scenarios: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("loom-shot-batch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("shots"), withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        let screen = """
        state title = "Receipt"
        Text(title)
        """
        try screen.write(to: folder.appendingPathComponent("receipt.loom"), atomically: true, encoding: .utf8)
        try scenarios.write(to: folder.appendingPathComponent("receipt.mock.json"), atomically: true, encoding: .utf8)
        return folder
    }
}
