import Foundation
import XCTest
import LoomGeometry
@testable import LoomUICore
@testable import LoomUIWindows

final class TextShaperTests: XCTestCase {
    private var courier: LoomDirectWriteFont { LoomDirectWriteFont(name: "Courier New", size: 10)! }

    private func shaper(_ text: String) -> LoomTextShaper {
        LoomTextShaper(runs: [LoomTextRun(text: text, style: LoomTextStyle(font: courier))])
    }

    private func lines(_ text: String, _ width: CGFloat) -> [Int] {
        let shaper = shaper(text)
        var counts: [Int] = []
        var start = 0
        while start < text.utf16.count, counts.count < 50 {
            let count = shaper.breakCount(from: start, width: width)
            counts.append(count)
            start += max(count, 1)
        }
        return counts
    }

    func testBreaksMatchCoreTextsTypesetter() {
        let cases: [(String, CGFloat, [Int], Int)] = [
            ("hello world foo bar", 30, [4, 2, 4, 2, 4, 3], 4),
            ("hello world foo bar", 36, [6, 6, 4, 3], 5),
            ("hello world foo bar", 60, [6, 10, 3], 9),
            ("hello world foo bar", 66, [6, 10, 3], 10),
            ("hello world foo bar", 1000, [19], 19),
            ("hello\nworld", 200, [6, 5], 6),
            ("hello\nworld", 20, [3, 3, 3, 2], 3),
            ("ab\r\ncd", 200, [4, 2], 4),
            ("supercalifragilistic", 30, [4, 4, 4, 4, 4], 4),
            ("supercalifragilistic", 0, Array(repeating: 1, count: 20), 1),
            ("supercalifragilistic", -5, Array(repeating: 1, count: 20), 1),
            ("aaaa    bbbb", 30, [8, 4], 4),
            ("aaaa    bbbb", 24, [3, 5, 3, 1], 3),
            ("hello-world", 42, [6, 5], 6),
            ("hello-world", 36, [5, 1, 5], 5),
            ("foo/bar/baz.qux", 30, [4, 4, 4, 3], 4),
            ("foo/bar/baz.qux", 48, [4, 4, 7], 7),
            ("a\u{1F600}\u{1F600}b", 12, [1, 2, 2, 1], 1),
            ("e\u{0301}e\u{0301}e\u{0301}", 6, [2, 2, 2], 2),
            ("one, two. three", 30, [5, 5, 4, 1], 4),
            ("one, two. three", 54, [5, 5, 5], 8),
        ]
        for (text, width, expected, cluster) in cases {
            XCTAssertEqual(lines(text, width), expected, "\(text.debugDescription) at \(width)")
            XCTAssertEqual(shaper(text).clusterCount(from: 0, width: width), cluster, "\(text.debugDescription) at \(width)")
        }
        XCTAssertEqual(shaper("hello world").breakCount(from: 11, width: 100), 0)
        XCTAssertEqual(shaper("hello world").clusterCount(from: 11, width: 100), 0)
    }

    func testLinesKeepTheirPlaceInTheText() {
        let shaper = shaper("hello world")
        let world = shaper.line(from: 6, count: 5)
        XCTAssertEqual(world.range, NSRange(location: 6, length: 5))
        XCTAssertEqual(world.width, 5 * LoomTextLine("x", style: LoomTextStyle(font: courier)).width, accuracy: 1e-3)
        XCTAssertEqual(world.offset(at: 6), 0)
        XCTAssertEqual(world.index(at: CGPoint(x: world.width + 1, y: 0)), 11)
        XCTAssertEqual(shaper.line(from: 0, count: 0).range, NSRange(location: 0, length: 11))
        XCTAssertEqual(shaper.line(from: 6, count: 0).range, NSRange(location: 6, length: 5))
        let x = LoomTextLine("x", style: LoomTextStyle(font: courier)).width
        let token = LoomTextLine("\u{2026}", style: LoomTextStyle(font: courier))
        XCTAssertEqual(shaper.line(from: 6, count: 0).truncated(to: 3 * x + token.width + 0.01, .end, token: token)?.glyphCount, 4)
        XCTAssertEqual(shaper.line(from: 0, count: 5, offset: 20).width, shaper.line(from: 0, count: 5).width)
        let newline = self.shaper("ab\ncd").line(from: 0, count: 3)
        XCTAssertEqual(newline.width, 2 * LoomTextLine("x", style: LoomTextStyle(font: courier)).width, accuracy: 1e-3)
        XCTAssertEqual(newline.trailingWhitespaceWidth, 0)
    }

    func testALineFromTheMiddleKeepsItsRunsInksAndTruncates() throws {
        let red = LoomCoreColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), blue = LoomCoreColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
        let shaper = LoomTextShaper(runs: [LoomTextRun(text: "hello ", style: LoomTextStyle(font: courier, ink: .color(red))), LoomTextRun(text: "wor", style: LoomTextStyle(font: courier, ink: .color(blue))), LoomTextRun(text: "ld", style: LoomTextStyle(font: courier, ink: .context))])
        let world = shaper.line(from: 6, count: 5)
        let ctx = LoomGraphicsContext(width: 100, height: 20)
        ctx.setFillColor(LoomCoreColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
        world.draw(in: ctx)
        let colors: [[CGFloat]] = ctx.drawing().commands.compactMap {
            guard case let .glyphs(glyphs) = $0 else { return nil }
            return glyphs.paint.color.components.map { Array($0.prefix(3)) }
        }
        XCTAssertEqual(colors, [[0, 0, 1], [0, 1, 0]])
        let token = LoomTextLine("\u{2026}", style: LoomTextStyle(font: courier))
        let x = LoomTextLine("x", style: LoomTextStyle(font: courier)).width
        let cut = try XCTUnwrap(world.truncated(to: 3 * x + token.width + 0.01, .end, token: token))
        XCTAssertEqual(cut.glyphCount, 4)
        XCTAssertEqual(cut.width, 3 * x + token.width, accuracy: 0.5)
        let tail = try XCTUnwrap(world.truncated(to: 2 * x + token.width + 0.01, .start, token: token))
        XCTAssertEqual(tail.glyphCount, 3)
    }
}
