import Foundation
@testable import LoomTools
import XCTest

final class ThemeExportPortableTests: XCTestCase {
    private func fixture(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }

    func testHexRoundTripAndFontDarkMetadata() throws {
        XCTAssertEqual(LoomThemeArtifact.hex([1, 0, 0.5]), "#ff0080ff")
        XCTAssertEqual(LoomThemeArtifact.hex([0.2, 0.4, 0.6, 0.5]), "#33669980")
        XCTAssertNil(LoomThemeArtifact.hex([1, 0]))
        let payload = LoomThemeArtifact.exported(colors: ["accent": "#33669980", "text": "#FF0080"],
            fontSizes: ["body": (13.5, "medium")], isDark: true)
        let data = try JSONSerialization.data(withJSONObject: payload)
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let decoded = try XCTUnwrap(LoomThemeArtifact.decode(raw))
        XCTAssertEqual(decoded.colors["accent"]?.0, 0x336699)
        XCTAssertEqual(decoded.colors["accent"]?.1, 128.0 / 255)
        XCTAssertEqual(decoded.colors["text"]?.0, 0xff0080)
        XCTAssertEqual(decoded.colors["text"]?.1, 1)
        XCTAssertEqual(decoded.fonts?["body"]?.0, 13.5)
        XCTAssertEqual(decoded.fonts?["body"]?.1, "medium")
        XCTAssertTrue(decoded.isDark)
    }

    func testMalformedEntriesPreserveExistingSkipAndDefaultSemantics() throws {
        XCTAssertNil(LoomThemeArtifact.decode(["fonts": [:]]))
        XCTAssertNil(LoomThemeArtifact.decode(["colors": ["bad": 1]]))
        let decoded = try XCTUnwrap(LoomThemeArtifact.decode([
            "colors": ["valid": "#00112200", "missingHash": "001122", "badDigit": "#xx0022", "short": "#123"],
            "fonts": ["good": [14, "regular"], "wrongWeight": [14, 2], "wrongSize": ["14", "regular"], "wrongCount": [13]],
        ]))
        XCTAssertEqual(decoded.colors.count, 1)
        XCTAssertEqual(decoded.colors["valid"]?.0, 0x001122)
        XCTAssertEqual(decoded.colors["valid"]?.1, 0)
        XCTAssertEqual(decoded.fonts?.count, 1)
        XCTAssertEqual(decoded.fonts?["good"]?.0, 14)
        XCTAssertFalse(decoded.isDark)
        XCTAssertNil(LoomThemeArtifact.decode(["colors": [:]])?.fonts)
        XCTAssertEqual(LoomThemeArtifact.decode(["colors": [:], "fonts": [:]])?.fonts?.count, 0)
    }

    func testOrderFallbackAndDuplicateNames() {
        let light: [String: Any] = ["colors": ["text": "#000000"]]
        let dark: [String: Any] = ["colors": ["text": "#ffffff"]]
        XCTAssertEqual(LoomThemeArtifact.orderedPayloads(["light": light, "dark": dark, "junk": 1]).map(\.name), ["dark", "light"])
        let ordered = LoomThemeArtifact.orderedPayloads(["light": light, "dark": dark, "order": ["light", "missing", "dark", "light"]])
        XCTAssertEqual(ordered.map(\.name), ["light", "dark", "light"])
        XCTAssertEqual((ordered.last?.payload["colors"] as? [String: String])?["text"], "#000000")
    }

    func testExportWritesStableJSONAndSkipsOnlyCompleteUnchangedArtifacts() throws {
        try fixture { directory in
            let light = LoomThemeArtifact.exported(colors: ["text": "#000000"], fontSizes: [:], isDark: false)
            let dark = LoomThemeArtifact.exported(colors: ["text": "#ffffff"], fontSizes: [:], isDark: true)
            let themes = [(name: "light", payload: light), (name: "dark", payload: dark)]
            let names = ["z-icon", "a-icon"]
            var requests: [String] = []
            let image: (String) -> Data? = { name in requests.append(name); return Data(name.utf8) }
            LoomThemeArtifact.export(themes, to: directory, imageNames: names, png: image)
            XCTAssertEqual(requests, names)
            let jsonURL = directory.appendingPathComponent("themes.json")
            let original = try Data(contentsOf: jsonURL)
            let expected = try JSONSerialization.data(withJSONObject: ["light": light, "dark": dark, "order": ["light", "dark"]], options: [.prettyPrinted, .sortedKeys])
            XCTAssertEqual(original, expected)
            let images = directory.appendingPathComponent("images")
            XCTAssertEqual(try Data(contentsOf: images.appendingPathComponent("a-icon.png")), Data("a-icon".utf8))
            try Data([1]).write(to: images.appendingPathComponent("ignored.txt"))
            XCTAssertEqual(LoomThemeArtifact.exportedImageNames(in: directory), ["a-icon", "z-icon"])

            requests.removeAll()
            LoomThemeArtifact.export(themes, to: directory, imageNames: names, png: image)
            XCTAssertTrue(requests.isEmpty)
            try FileManager.default.removeItem(at: images.appendingPathComponent("z-icon.png"))
            LoomThemeArtifact.export(themes, to: directory, imageNames: names, png: image)
            XCTAssertEqual(requests, names)
            requests.removeAll()
            LoomThemeArtifact.export(Array(themes.reversed()), to: directory, imageNames: names, png: image)
            XCTAssertEqual(requests, names)
            let changed = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: jsonURL)) as? [String: Any])
            XCTAssertEqual(changed["order"] as? [String], ["dark", "light"])
        }
    }

    func testMissingImageProviderStillWritesThemeJSON() throws {
        try fixture { directory in
            let theme = LoomThemeArtifact.exported(colors: [:], fontSizes: [:], isDark: false)
            LoomThemeArtifact.export([(name: "empty", payload: theme)], to: directory, imageNames: ["missing"], png: nil)
            XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("themes.json").path))
            XCTAssertEqual(LoomThemeArtifact.exportedImageNames(in: directory), [])
        }
    }
}
