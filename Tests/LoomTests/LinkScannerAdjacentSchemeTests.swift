import Foundation
import XCTest
@testable import LoomCore

final class LinkScannerAdjacentSchemeTests: XCTestCase {
    func testUnsupportedAndIncompleteSchemesDoNotHideAdjacentLinks() {
        let cases: [(String, [String])] = [
            ("(slack://open?x=example.com)(https://example.org)", ["https://example.org"]),
            ("[mongodb://a.com:27017,b.com:27017/db][https://example.org]", ["https://example.org"]),
            ("{javascript://example.com/path(https://embedded.example.org)}{https://example.org}", ["https://example.org"]),
            ("(https://)(example.org)", ["example.org"]),
            ("slack://open?redirect=https://embedded.example.org", []),
            ("mongodb://a.com:27017,b.com:27017/db", []),
            ("javascript://example.com(path)", [])
        ]
        for (text, expected) in cases {
            let links = LoomLinkScanner.ranges(in: Array(text.utf16)).map { (text as NSString).substring(with: $0) }
            XCTAssertEqual(links, expected, text)
        }
    }
}
