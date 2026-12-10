import Foundation
import XCTest
import LoomCore
@testable import LoomUICore

final class TextMarkupTests: XCTestCase {
    func testMarkdownTakesOutBoldMarkersAndLinks() {
        let md = LoomMarkdown.parse("a **b** [c](d)")
        XCTAssertEqual(md.string, "a b c")
        XCTAssertEqual(md.bold, [NSRange(location: 2, length: 1)])
        XCTAssertEqual(md.links.map { $0.range }, [NSRange(location: 4, length: 1)])
        XCTAssertEqual(md.links.map { $0.target }, ["d"])
    }

    func testMarkdownLinksHonourEscapedBrackets() {
        let md = LoomMarkdown.parse(#"[a\]b](x\)y) z"#)
        XCTAssertEqual(md.string, "a]b z")
        XCTAssertEqual(md.links.map { $0.range }, [NSRange(location: 0, length: 3)])
        XCTAssertEqual(md.links.map { $0.target }, ["x)y"])
    }

    func testLinksOnlyMarkdownKeepsTheStars() {
        let md = LoomMarkdown.parse("**a** [b](c)", bold: false)
        XCTAssertEqual(md.string, "**a** b")
        XCTAssertEqual(md.bold, [])
        XCTAssertEqual(md.links.map { $0.range }, [NSRange(location: 6, length: 1)])
        XCTAssertEqual(LoomMarkdown.parse("[a] (b)").string, "[a] (b)")
    }

    func testMarkdownAppliesInsideSpans() {
        let plain = LoomTextMarkup.spanText(.list([.record(["text": "Title\n", "size": 18]), .record(["text": "a **b** [c](u) d", "size": 13])]), markdown: "medium", boldInk: nil)
        XCTAssertEqual(plain.string, "Title\na b c d")
        XCTAssertEqual(plain.runs.first { $0.weight == "medium" }?.range, NSRange(location: 8, length: 1))
        XCTAssertEqual(plain.runs.first { $0.weight == "medium" }?.size, 13)
        XCTAssertEqual(plain.links.map { $0.target }, ["u"])
        XCTAssertEqual(plain.links.first?.range, NSRange(location: 10, length: 1))
        XCTAssertEqual(plain.runs.first?.size, 18)
        let untouched = LoomTextMarkup.spanText(.list([.record(["text": "a **b**"])]), markdown: "", boldInk: nil)
        XCTAssertEqual(untouched.string, "a **b**")
        let links = LoomTextMarkup.spanText(.list([.record(["text": "t***@g.com [x](y)"])]), markdown: LoomMarkdown.linksOnly, boldInk: nil)
        XCTAssertEqual(links.string, "t***@g.com x")
        let rich = LoomTextMarkup.spanText(.list([.record(["text": "a `b` ~~c~~", "color": "red"])]), markdown: LoomRichMarkdown.mode, boldInk: nil)
        XCTAssertEqual(rich.string, "a b c")
        XCTAssertEqual(rich.runs.first { $0.code }?.color, ColorRef(Value.string("red")))
        XCTAssertEqual(rich.runs.first { $0.strike }?.range, NSRange(location: 4, length: 1))
    }
}
