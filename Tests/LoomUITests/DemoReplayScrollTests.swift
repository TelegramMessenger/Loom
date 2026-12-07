import AppKit
import LoomCompiler
import LoomCore
@testable import LoomTools
import LoomUI
import XCTest

final class DemoReplayScrollTests: XCTestCase {
    func testScrollReversalAtLeadingEdgeIsReplayedAndExported() throws {
        for horizontal in [false, true] {
            let axis = horizontal ? "(.horizontal)" : ""
            let childSize = horizontal ? "width: 1500, height: 60" : "height: 1500"
            let source = """
            ScrollView\(axis) {
                Rect().frame(\(childSize))
            }.id("scroller")
            """
            let view = try makeView(source)
            let scroll = try XCTUnwrap(view.element(id: "scroller"))
            let replay = record([-40, -20, 50, 25], in: view, scroll: scroll, horizontal: horizontal)

            XCTAssertEqual(offset(scroll, horizontal: horizontal), 75)
            try replay.play(view)
            XCTAssertEqual(offset(scroll, horizontal: horizontal), 75)

            let exported = try XCTUnwrap(replay.test)
            let steps = exported.split(separator: "\n").filter { $0.contains("scroll(") }
            XCTAssertEqual(steps, [#"    scroll(-60.0, id: "scroller")"#, #"    scroll(75.0, id: "scroller")"#])
            try checkExport(exported, screen: source)
        }
    }

    func testScrollReversalAtTrailingEdgePreservesTheReverseDistance() throws {
        let view = try makeView("""
        ScrollView {
            Rect().frame(height: 1500)
        }.id("scroller")
        """)
        let scroll = try XCTUnwrap(view.element(id: "scroller"))
        view.scroll(scroll, toOffset: scroll.maxScrollOffset, animated: false)
        let end = scroll.scrollOffset.y
        XCTAssertGreaterThan(end, 75)
        let replay = record([40, 20, -50, -25], in: view, scroll: scroll, horizontal: false)

        XCTAssertEqual(scroll.scrollOffset.y, end - 75)
        try replay.play(view)
        XCTAssertEqual(scroll.scrollOffset.y, end - 75)
    }

    private func makeView(_ source: String) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 400, height: 220))
        view.updateNow()
        return view
    }

    private func record(_ deltas: [CGFloat], in view: LoomView, scroll: Element, horizontal: Bool) -> DemoReplay {
        let replay = DemoReplay()
        replay.start(view)
        for delta in deltas {
            replay.append(.scroll("scroller", Double(delta)))
            if horizontal { view.scroll(scroll, byX: delta) } else { view.scroll(scroll, by: delta) }
        }
        replay.stop()
        return replay
    }

    private func offset(_ scroll: Element, horizontal: Bool) -> CGFloat {
        horizontal ? scroll.scrollOffset.x : scroll.scrollOffset.y
    }

    private func checkExport(_ body: String, screen: String) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("loom-scroll-replay-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try screen.write(to: folder.appendingPathComponent("scroll.loom"), atomically: true, encoding: .utf8)
        let test = folder.appendingPathComponent("scroll.test.loom")
        let end = try XCTUnwrap(body.lastIndex(of: "}"))
        let check = #"    expect(element("scroller").scrollOffset == 75)"#
        try (body[..<end] + check + "\n}\n").write(to: test, atomically: true, encoding: .utf8)
        let report = try LoomDeveloperTools().test(test)
        XCTAssertEqual(report.passed, 1, report.tests.compactMap(\.error).joined(separator: "\n"))
    }
}
