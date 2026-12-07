import XCTest
@testable import LoomCompiler

final class DocsUTF8LimitTests: XCTestCase {
    func testEmbeddedGrepResultsFitTheAdvertisedByteLimit() throws {
        let output = try XCTUnwrap(LoomDocs.lookup("grep to"))
        XCTAssertLessThanOrEqual(output.utf8.count, 4000)
        XCTAssertTrue(output.contains("cut at 4000 bytes"))
        XCTAssertGreaterThan(output.split(separator: "\n").count, 20)
    }

    func testShortBudgetsKeepWholeGraphemesAndUncutText() {
        let emoji = "👩🏽‍💻"
        let width = emoji.utf8.count
        XCTAssertEqual(LoomDocs.clip(emoji + "éé", width + 1), emoji)
        XCTAssertEqual(LoomDocs.clip(emoji + "éé", width - 1), "")
        XCTAssertEqual(LoomDocs.clip(emoji, width), emoji)
        XCTAssertEqual(LoomDocs.clip("ééééé", 9), "éééé")
        XCTAssertEqual(LoomDocs.clip("é", 0), "")
    }
}
