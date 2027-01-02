@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore

final class PageFieldTests: DesktopTextTestCase {
    override var size: CGSize { CGSize(width: 300, height: 400) }

    func testASelectionMadeBackwardsIsMarkedByAnInputMethodUnderTheMenu() throws {
        let screen = try open("VStack { TextField(\"Name\").id(\"name\").frame(width: 300, height: 30) }")
        XCTAssertTrue(screen.focus(on: "name"))
        screen.frame(size, scale: 1, time: 0)
        screen.type("hello")
        for _ in 0..<3 { screen.key("left", modifiers: 1) }
        screen.frame(size, scale: 1, time: 0)
        let field = try XCTUnwrap(screen.typing)
        XCTAssertGreaterThan(field.edit.anchor, field.edit.caret)
        let caret = try XCTUnwrap(screen.caret(field.session, 3..<3))
        screen.click(CGPoint(x: caret.midX, y: caret.midY), button: 1)
        screen.frame(size, scale: 1, time: 0)
        XCTAssertNotNil(screen.openMenu)
        screen.edit(1, session: field.session, range: 0..<5, text: "hello", selected: nil)
        XCTAssertEqual(field.edit.selection, 2..<5)
    }
}
