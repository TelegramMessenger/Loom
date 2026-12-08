import AppKit
import LoomCompiler
import XCTest
@testable import LoomUI

final class MenuPointerRowsTests: XCTestCase {
    func testPointerRowsKeepEntryOrderAndFirstDuplicate() throws {
        let document = try LoomCompiler.compile("""
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 26, height: 24).background(.surface).offset(x: 55, y: 30).id("menu.2")
            Rect().frame(width: 56, height: 30).background(.surface).offset(x: 0, y: 30).id("menu.2")
            Rect().frame(width: 35, height: 24).background(.surface).offset(x: 8, y: 32).id("menu.3")
            Rect().frame(width: 31, height: 25).background(.surface).offset(x: 12, y: 35).id("menu.1")
            Rect().frame(width: 32, height: 21).background(.surface).id("menu.0")
            Rect().frame(width: 32, height: 8).background(.surface).offset(x: 55, y: 65).id("menu.4")
        }.fillWidth().fillHeight()
        """)
        let view = LoomView(document: document, frame: NSRect(x: 0, y: 0, width: 120, height: 100), trust: .app)
        view.updateNow()
        var inert = LoomMenuEntry(title: "Inert")
        inert.inert = true
        let entries = [LoomMenuEntry(title: "First"), LoomMenuEntry(title: "Disabled", enabled: false), LoomMenuEntry(title: "Duplicate"), inert, LoomMenuEntry(title: "", separator: true)]

        func reference(_ point: CGPoint, highlight: Bool) -> Int? {
            entries.indices.first { index in
                guard entries[index].selectable, let row = view.element(id: "menu.\(index)") else { return false }
                return view.rect(of: row).insetBy(dx: highlight ? 5 : 0, dy: highlight ? 1 : 0).contains(point)
            }
        }

        func hit(_ x: CGFloat, _ y: CGFloat) -> (Int?, Int?) {
            let rows = LoomMenuPresenter.pointerRows(in: view, entries: entries, at: CGPoint(x: x, y: y), includingHighlight: true)
            return (rows.hovered, rows.highlighted)
        }
        XCTAssertEqual(hit(15, 42).0, 1)
        XCTAssertEqual(hit(65, 42).0, 2)
        XCTAssertNil(hit(3, 42).0)
        XCTAssertNil(hit(64, 69).0)
        XCTAssertNil(hit(12, 25).0)
        XCTAssertEqual(hit(2, 8).0, 0)
        XCTAssertNil(hit(2, 8).1)

        for y in 0..<75 {
            for x in 0..<95 {
                let point = CGPoint(x: x, y: y)
                let both = LoomMenuPresenter.pointerRows(in: view, entries: entries, at: point, includingHighlight: true)
                let hover = LoomMenuPresenter.pointerRows(in: view, entries: entries, at: point, includingHighlight: false)
                XCTAssertEqual(both.hovered, reference(point, highlight: false))
                XCTAssertEqual(both.highlighted, reference(point, highlight: true))
                XCTAssertEqual(hover.hovered, both.hovered)
                XCTAssertNil(hover.highlighted)
            }
        }
    }
}
