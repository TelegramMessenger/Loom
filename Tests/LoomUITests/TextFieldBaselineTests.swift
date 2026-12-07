import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class TextFieldBaselineTests: XCTestCase {
    func testSingleLineFieldBaselinesRespectVerticalMargins() throws {
        let doc = try LoomCompiler.compile("""
        HStack(alignment: .firstBaseline) {
            Text("Name").font(size: 24).id("label")
            TextField("Plain").frame(width: 64, height: 28).id("plain")
            TextField("Balanced").frame(width: 64, height: 28).margin(v: 4).id("balanced")
            TextField("Top").frame(width: 64, height: 28).margin(top: 12).id("top")
            TextField("Bottom").frame(width: 64, height: 28).margin(bottom: 10).id("bottom")
        }
        """)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 100))
        view.updateNow()
        let label = try XCTUnwrap(view.element(id: "label"))
        let labelBaseline = label.frame.minY + (try XCTUnwrap(view.textSystem.firstBaseline(label)))
        for id in ["plain", "balanced", "top", "bottom"] {
            let element = try XCTUnwrap(view.element(id: id))
            let field = try XCTUnwrap(view.textField(for: element))
            XCTAssertEqual(field.frame.minY + field.firstBaselineOffsetFromTop, labelBaseline, accuracy: 0.1, id)
        }
    }
}
