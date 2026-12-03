#if os(iOS)
import LoomPlatform
import XCTest
@testable import LoomUI

final class SearchFieldTests: XCTestCase {
    private var window: UIWindow!

    override func setUp() {
        super.setUp()
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        window.makeKeyAndVisible()
    }

    override func tearDown() {
        window.endEditing(true)
        window.isHidden = true
        window = nil
        super.tearDown()
    }

    private static let image: CGImage = {
        UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { context in
            UIColor.gray.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }.cgImage!
    }()

    private func search() -> LoomSearchView {
        let style = LoomSearchView.Style(background: UIColor.white.cgColor, searchImage: Self.image, clearImage: Self.image, placeholder: "Search", textColor: .black, placeholderColor: .gray)
        let view = LoomSearchView(frame: CGRect(x: 0, y: 0, width: 200, height: 30), style: style)
        window.addSubview(view)
        return view
    }

    private func tokens() -> LoomTokenizedView {
        let style = LoomTokenizedView.Style(background: .white, grayBackground: .lightGray, textColor: .black, grayTextColor: .gray, underSelectColor: .blue, accentColor: .blue, accentSelectColor: .systemBlue, redColor: .red, clearImage: Self.image, placeholder: "To")
        let view = LoomTokenizedView(frame: CGRect(x: 0, y: 0, width: 280, height: 40), style: style)
        window.addSubview(view)
        view.setTokens([LoomInputToken(id: 1, title: "Anna"), LoomInputToken(id: 2, title: "Boris")], animated: false)
        return view
    }

    func testVoiceOverActivationRefocusesASearchThatKeptItsText() throws {
        let view = search()
        view.change(state: .focus, animated: false)
        let input = try XCTUnwrap(view.input)
        XCTAssertTrue(input.isFirstResponder)
        input.string = "loom"
        XCTAssertFalse(view.textFieldShouldReturn(input))
        XCTAssertFalse(input.isFirstResponder)
        XCTAssertEqual(view.state, .focus)
        XCTAssertTrue(view.accessibilityActivate())
        XCTAssertTrue(input.isFirstResponder)
        XCTAssertEqual(view.query, "loom")
    }

    func testEscapeWithAModifierDoesNotClearTheSearch() throws {
        let view = search()
        view.change(state: .focus, animated: false)
        let input = try XCTUnwrap(view.input)
        input.string = "loom"
        let onKey = try XCTUnwrap(input.onKey)
        XCTAssertFalse(onKey(.keyboardEscape, .shift))
        XCTAssertEqual(view.query, "loom")
        XCTAssertTrue(onKey(.keyboardEscape, []))
        XCTAssertEqual(view.query, "")
    }

    func testModifiedArrowsDoNotMoveTheTokenSelection() throws {
        let view = tokens()
        let onKey = try XCTUnwrap(view.input.onKey)
        for flags: UIKeyModifierFlags in [.shift, .command, .alternate, .control] {
            XCTAssertFalse(onKey(.keyboardLeftArrow, [flags, .numericPad]))
            XCTAssertNil(view.selectedIndex)
        }
        XCTAssertTrue(onKey(.keyboardLeftArrow, .numericPad))
        XCTAssertEqual(view.selectedIndex, 1)
        XCTAssertFalse(onKey(.keyboardRightArrow, .shift))
        XCTAssertEqual(view.selectedIndex, 1)
        XCTAssertTrue(onKey(.keyboardRightArrow, []))
        XCTAssertNil(view.selectedIndex)
    }
}
#endif
