@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import XCTest

final class QuoteTests: XCTestCase {
    private let code = "[\"text\": \"site\", \"quote\": [\"id\": \"c\", \"code\": true, \"header\": \"Swift\", \"link\": \"copy\"]]"

    private func run(_ source: String, _ steps: [String] = [], drawn: @escaping (Screen) -> Void = { _ in }) throws -> (screen: Screen, events: [String]) {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 200, height: 200), state: [:])
        var events: [String] = []
        screen.emitted = { events.append(([$0] + $1.map(\.text)).joined(separator: " ")); return true }
        XCTAssertTrue(try Desktop.run(screen, Options(["quote.loom", "--scale", "1"] + steps + ["--shot", temporaryFile(".png").path])))
        drawn(screen)
        return (screen, events)
    }

    private func text(_ spans: String, _ modifiers: String = "") -> String {
        "VStack { Text(spans: [\(spans)]).font(size: 13)\(modifiers).fillWidth() }.onLink { emit(\"open\", url) }"
    }

    private func span(_ text: String, quote id: String? = nil) -> String {
        "[\"text\": \"\(text)\"" + (id.map { ", \"quote\": [\"id\": \"\($0)\"]" } ?? "") + "]"
    }

    func testAQuoteWithoutRoomForALineIsLaidOutAgainInAWiderPlace() throws {
        var kept: [Bool?] = [], lines: [Int?] = []
        _ = try run("ZStack { Text(spans: [\(span("word", quote: "q"))]).font(size: 13).fillWidth() Image(\"probe\").frame(width: 1, height: 1) }") { screen in
            guard kept.isEmpty, let text = screen.hit(CGPoint(x: 100, y: 100), { $0.kind == .text })?.element else { return }
            for width in [20, 200] as [CGFloat] {
                _ = screen.type.measureText(text, maxWidth: width)
                lines.append(ElementText.measured(text)?.lines)
                kept.append(screen.type.textBrokeLines(text))
            }
        }
        XCTAssertEqual(lines, [0, 1])
        XCTAssertEqual(kept, [nil, false])
    }

    func testAPressOnTheHeaderLeavesTheCodeUnselected() throws {
        let source = text(code, ".selectable()"), linked = source.replacingOccurrences(of: "\"text\": \"site\"", with: "\"text\": \"site\", \"link\": \"copy\"")
        XCTAssertNil(try run(source, ["--select", "20,90,20,90,2"]).screen.selectedText)
        XCTAssertEqual(try run(source, ["--select", "20,112,20,112,2"]).screen.selectedText, "site")
        XCTAssertEqual(try run(source, ["--mouse-down", "10,90", "--mouse-drag", "13,90", "--mouse-up", "13,90"]).events, ["open copy"])
        XCTAssertNil(try run(linked, ["--menu", "20,90"]).screen.selectedText)
        XCTAssertEqual(try run(linked, ["--menu", "20,112"]).screen.selectedText, "site")
    }
}
