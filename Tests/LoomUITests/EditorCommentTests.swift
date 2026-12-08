import AppKit
import XCTest
@testable import LoomTools

final class EditorCommentTests: XCTestCase {
    @MainActor
    func testToggleCommentsPreservesLineEndingsAndSelection() {
        for separator in ["\r\n", "\r", "\n"] {
            let code = LoomCodeTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 160))
            let block = ["  Text(\"🐈\")", "  ", "    Divider()", ""].joined(separator: separator)
            let marked = ["  // Text(\"🐈\")", "  ", "  //   Divider()", ""].joined(separator: separator)
            let suffix = "Text(\"next\")"
            code.string = block + suffix
            code.setSelectedRange(NSRange(location: 0, length: block.utf16.count))
            code.toggleComment()
            XCTAssertEqual(code.string, marked + suffix)
            XCTAssertEqual(code.selectedRange(), NSRange(location: 0, length: marked.utf16.count))
            code.toggleComment()
            XCTAssertEqual(code.string, block + suffix)
            XCTAssertEqual(code.selectedRange(), NSRange(location: 0, length: block.utf16.count))
        }
    }
}
