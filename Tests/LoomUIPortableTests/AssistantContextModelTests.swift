@testable import LoomUI
import XCTest

final class AssistantContextModelTests: XCTestCase {
    func testScreenAndChip() {
        XCTAssertEqual(LoomScreenReport.kind(forTypeName: "ChatListLoomScreenHostController<Item>"), "chat_list")
        XCTAssertEqual(AssistantContextPolicy.chipTitle(AssistantContextZone.editor.placeTitle), "Working with: Loom Editor")
        XCTAssertEqual(AssistantContextPolicy.defaultSymbol(nil, for: .chat), "bubble.left")
        XCTAssertEqual(AssistantContextPolicy.defaultSymbol("custom", for: .chat), "custom")
    }

    func testVisibleText() {
        XCTAssertFalse(AssistantContextPolicy.isVisibleAlpha(0.01))
        XCTAssertTrue(AssistantContextPolicy.isVisibleAlpha(0.02))
        var seen = Set<String>()
        var result: [String] = []
        let long = String(repeating: "a", count: 400)
        for value in [" \n", " Hello ", "Hello", long + "b", long + "c", "extra"] {
            AssistantContextPolicy.appendVisibleText(value, into: &result, seen: &seen, limit: 3)
        }
        XCTAssertEqual(result, ["Hello", long, long])
    }
}
