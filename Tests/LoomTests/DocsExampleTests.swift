import XCTest
@testable import LoomCompiler

final class DocsExampleTests: XCTestCase {
    func testStateGuideClockExampleUsesUnixSeconds() throws {
        let page = try XCTUnwrap(LoomDocs.page("state"))
        XCTAssertTrue(page.contains("Text(formatDate(now, \"time\"))"))
        XCTAssertFalse(page.contains("formatDate(now / 1000"))
    }
}
