import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@_spi(LoomTools) @testable import LoomUI

final class ScrollHysteresisTests: XCTestCase {
    func testADocumentCollapsesAHeaderWithHysteresisFromTheOffsetBinding() throws {
        let view = try rendered("""
        state y = 0
        state collapsed = false
        state toggles = []
        VStack(spacing: 0) {
            Rect().frame(height: collapsed ? 56 : 200).fillWidth().id("header")
            ScrollView(offset: $y) {
                List { for i in range(60) key i { Text("Row \\(i)").frame(height: 40).fillWidth() } }
            }.onChange {
                if !collapsed && newValue >= 0.6 * 100 {
                    collapsed = true
                    toggles.append(newValue)
                } else if collapsed && newValue <= 0.5 * 100 {
                    collapsed = false
                    toggles.append(newValue)
                }
            }.grow().id("s")
        }
        """, width: 400, height: 600)
        let scroll = try XCTUnwrap(view.element(id: "s"))
        func offset(_ value: Double) {
            view.scroll(scroll, toOffset: CGFloat(value), animated: false)
            view.updateNow()
        }
        func toggles() -> [Double] { (view.runtime.value(of: "toggles")?.asList ?? []).compactMap(\.asDouble) }
        XCTAssertEqual(view.element(id: "header")?.frame.height, 200)
        for value in [10.0, 30, 59] { offset(value) }
        XCTAssertEqual(toggles(), [])
        offset(61)
        XCTAssertEqual(toggles(), [61])
        XCTAssertEqual(view.element(id: "header")?.frame.height, 56)
        for value in [55.0, 52, 51, 58, 70] { offset(value) }
        XCTAssertEqual(toggles(), [61])
        offset(49)
        XCTAssertEqual(toggles(), [61, 49])
        XCTAssertEqual(view.element(id: "header")?.frame.height, 200)
    }

    func testAnUnknownScreenMetaKeyStillCompiles() throws {
        XCTAssertNoThrow(try LoomCompiler.compile("meta cancelButtonState = \"cancel\"\nstate cancel = \"\"\nText(\"a\")"))
    }
}
