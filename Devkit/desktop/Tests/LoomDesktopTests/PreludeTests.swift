import Foundation
import XCTest
@testable import LoomDesktop

final class PreludeTests: XCTestCase {
    private func text(_ core: String, family: String? = nil) throws -> String {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("families"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        if let family { try Data(family.utf8).write(to: folder.appendingPathComponent("families/bars.loom")) }
        let prelude = folder.appendingPathComponent("prelude.loom")
        try Data(core.utf8).write(to: prelude)
        return try Prelude(prelude).text
    }

    func testBarFadeIsWrittenOut() throws {
        let colors = try text("{{barFadeColors}}"), stops = try text("{{barFadeStops}}")
        XCTAssertTrue(colors.hasPrefix("[color(.background, opacity: 0.6), color(.background, opacity: 0.6), color(.background, opacity: 0.599"), colors)
        XCTAssertTrue(colors.hasSuffix(", color(.background, opacity: 0.0)]"), colors)
        XCTAssertEqual(colors.components(separatedBy: "color(.background, opacity: ").count, 35)
        XCTAssertTrue(stops.hasPrefix("[0.0, 0.4, 0.41875, 0.4375, "), stops)
        XCTAssertTrue(stops.hasSuffix(", 0.98125, 1.0]"), stops)
        XCTAssertEqual(stops.components(separatedBy: ", ").count, 34)
    }

    func testPlaceholdersAreFilledInWhereverTheyStand() throws {
        let colors = try text("{{barFadeColors}}"), stops = try text("{{barFadeStops}}")
        let bar = "component Bar() { VStack {}.gradient(colors: {{barFadeColors}}, angle: 90, stops: {{barFadeStops}}) }"
        let sources = [
            "", "{", "{{", "}}", "component Plain() { VStack { Text(\"{ {\") } }", bar, bar + "\r\n" + bar + "\n",
            "{{barFadeStops}}{{barFadeColors}}{{barFadeStops}}", "a {{barFadeColors}}", "{{barFadeStops}} b", "{{{barFadeColors}}}", "{{{{barFadeStops}}}}",
            "{{barFade}} {{barFadeColors} {{ barFadeStops }} {{BarFadeStops}} {{barFadeStops", "{{other}} {{barFadeColors}} {{other}}",
            "Привіт 👩‍👩‍👧 {{barFadeColors}} é e\u{301}{{barFadeStops}} 漢字 {{", String(repeating: "x{{barFadeStops}}\n", count: 300),
        ]
        for source in sources {
            let expected = source.replacingOccurrences(of: "{{barFadeColors}}", with: colors).replacingOccurrences(of: "{{barFadeStops}}", with: stops)
            XCTAssertEqual(Array(try text(source).utf8), Array(expected.utf8), source)
        }
    }

    func testPlaceholdersOfFamiliesAreFilledIn() throws {
        let stops = try text("{{barFadeStops}}")
        XCTAssertEqual(try text("component Core() { Text(\"{{barFadeStops}}\") }", family: "component Bars() { Text(\"{{barFadeStops}}\") }"),
                       "component Core() { Text(\"\(stops)\") }\n\n//@family bars\ncomponent Bars() { Text(\"\(stops)\") }")
    }
}
