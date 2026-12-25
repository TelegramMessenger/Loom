#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
import LoomNavigation
@_spi(LoomDesktop) @testable import LoomUI
import XCTest

final class PortableRenderedRowsTests: XCTestCase {
    private let window = LoomViewWindow(size: CGSize(width: 100, height: 100))

    func testARowKeptOutsideTheViewportIsNotRendered() throws {
        let source = """
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for row in rows key row {
                    Rect().frame(width: 100, height: 40).id("row\\(row)")
                }
            }
        }.frame(width: 100, height: 100).id("scroll")
        """
        let view = LoomView(document: try LoomCompiler.compile(source, trust: .app), context: LoomUIContext(theme: .light, localize: { $0 }), frame: window.root.bounds, trust: .app)
        window.root.addSubview(view)
        view.runtime.set("rows", .list((0 ..< 50).map { .int($0) }))
        view.updateNow()
        let first = try XCTUnwrap(view.element(id: "row0")), scroll = try XCTUnwrap(view.element(id: "scroll"))
        XCTAssertTrue(view.isRendered(first))

        view.scroll(scroll, by: 60)
        view.updateNow()
        XCTAssertTrue(view.element(id: "row0") === first, "the first row was unbuilt: this test needs it kept")
        XCTAssertFalse(view.isRendered(first))
        XCTAssertTrue(view.isRendered(try XCTUnwrap(view.element(id: "row2"))))
    }

    func testTheHeaderHeldAtTheTopIsRenderedAndAFieldScrolledAwayKeepsItsFocus() throws {
        let source = """
        state rows = []
        state text = ""
        ScrollView {
            List(spacing: 0) {
                for row in rows key row {
                    if row == 0 { Rect().frame(width: 100, height: 20).sticky().id("header") }
                    else if row == 1 { TextField("Name", text: $text).frame(width: 100, height: 40).id("field") }
                    else { Rect().frame(width: 100, height: 40).id("row\\(row)") }
                }
            }
        }.frame(width: 100, height: 100).id("scroll")
        """
        let view = LoomView(document: try LoomCompiler.compile(source, trust: .app), context: LoomUIContext(theme: .light, localize: { $0 }), frame: window.root.bounds, trust: .app)
        window.root.addSubview(view)
        view.runtime.set("rows", .list((0 ..< 50).map { .int($0) }))
        view.updateNow()
        let header = try XCTUnwrap(view.element(id: "header")), field = try XCTUnwrap(view.element(id: "field"))
        view.scroll(try XCTUnwrap(view.element(id: "scroll")), by: 90)
        view.updateNow()
        XCTAssertTrue(view.isRendered(header))
        XCTAssertFalse(view.isRendered(field))
        XCTAssertNotNil(LoomViewInput(field, in: view).resolvedFocus)
    }
}
#endif
