import Foundation
import XCTest
import LoomGeometry
@testable import LoomCore
@testable import LoomUICore
@testable import LoomUIWindows

final class QuoteLayoutTests: XCTestCase {
    private var courier: LoomDirectWriteFont { LoomDirectWriteFont(name: "Courier New", size: 10)! }

    private func shaper(_ text: String) -> LoomTextShaper {
        LoomTextShaper(runs: [LoomTextRun(text: text, style: LoomTextStyle(font: courier))])
    }

    private func quote() -> LoomQuote {
        LoomQuote(id: "q", color: .token("accent"))
    }

    func testAQuotedParagraphIsInsetAndBoxed() {
        let text = "one two\nthree four"
        let shaper = shaper(text)
        let out = LoomQuoteLayout.lines(shaper, length: 18, width: 1000, limit: .max, quotes: [(NSRange(location: 8, length: 10), quote())],
                                        lineHeight: 12, spacing: 1, truncation: 0, ellipsis: LoomTextAttributes(font: courier))
        XCTAssertEqual(out.lines.map { $0.range.location }, [0, 8])
        XCTAssertEqual(out.origins.map { $0.x }, [0, 8])
        XCTAssertEqual(out.origins.map { $0.y }, [10, 28])
        XCTAssertEqual(out.rects.count, 1)
        guard let rect = out.rects.first else { return }
        let quoted = ceil(out.lines[1].trimmedWidth)
        XCTAssertEqual(rect.quote, 0)
        XCTAssertEqual(rect.frame, CGRect(x: 0, y: 16, width: quoted + 28, height: 20))
        XCTAssertEqual(out.width, quoted + 28)
        XCTAssertEqual(out.height, 37)
        XCTAssertFalse(out.truncated)
    }

    func testOverlappingBoxesMergeAndAllTakeTheWidest() {
        let rects = [LoomQuoteRect(frame: CGRect(x: 0, y: 0, width: 50, height: 20), quote: 0),
                     LoomQuoteRect(frame: CGRect(x: 0, y: 15, width: 80, height: 20), quote: 0),
                     LoomQuoteRect(frame: CGRect(x: 0, y: 100, width: 30, height: 10), quote: 1)]
        let combined = LoomQuoteLayout.combine(rects)
        XCTAssertEqual(combined.map(\.frame), [CGRect(x: 0, y: 0, width: 80, height: 35), CGRect(x: 0, y: 100, width: 80, height: 10)])
        XCTAssertEqual(combined.map(\.quote), [0, 1])
    }

    func testTheLastAllowedLineIsTruncated() {
        let text = "one two three four five six"
        let out = LoomQuoteLayout.lines(shaper(text), length: 27, width: 60, limit: 1, quotes: [(NSRange(location: 0, length: 27), quote())],
                                        lineHeight: 12, spacing: 1, truncation: 0, ellipsis: LoomTextAttributes(font: courier))
        XCTAssertEqual(out.lines.count, 1)
        XCTAssertTrue(out.truncated)
        XCTAssertLessThanOrEqual(out.lines[0].trimmedWidth, 60)
        XCTAssertEqual(out.origins.first?.x, 8)
    }
}
