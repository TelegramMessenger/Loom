#if os(iOS)
import LoomPlatform
import XCTest
@testable import LoomUI

final class TokenAccessibilityTests: XCTestCase {
    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 200))

    override func tearDown() {
        window.endEditing(true)
        window.isHidden = true
        super.tearDown()
    }

    private static let image: CGImage = {
        UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { context in
            UIColor.gray.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }.cgImage!
    }()

    private func tokens(_ count: Int) -> LoomTokenizedView {
        let style = LoomTokenizedView.Style(background: .white, grayBackground: .lightGray, textColor: .black, grayTextColor: .gray, underSelectColor: .blue, accentColor: .blue, accentSelectColor: .systemBlue, redColor: .red, clearImage: Self.image, placeholder: "To")
        let view = LoomTokenizedView(frame: CGRect(x: 10, y: 20, width: 280, height: 40), style: style)
        window.addSubview(view)
        window.isHidden = false
        view.setTokens((1...count).map { LoomInputToken(id: Int64($0), title: "Recipient \($0)") }, animated: false)
        return view
    }

    private func tokenElements(_ view: LoomTokenizedView) -> [UIAccessibilityElement] {
        (view.accessibilityElements ?? []).compactMap { $0 as? UIAccessibilityElement }
    }

    func testTokenElementsKeepTheirIdentityAcrossReads() throws {
        let view = tokens(3)
        let first = tokenElements(view)
        XCTAssertEqual(first.map { $0.accessibilityLabel }, ["Recipient 1", "Recipient 2", "Recipient 3"])
        XCTAssertTrue((view.accessibilityElements?.last as AnyObject?) === view.input)
        let second = tokenElements(view)
        XCTAssertEqual(second.count, 3)
        for (a, b) in zip(first, second) { XCTAssertTrue(a === b) }
        view.selectedIndex = 1
        XCTAssertEqual(first[1].accessibilityTraits, [.button, .selected])
        XCTAssertEqual(first[0].accessibilityTraits, .button)
        view.removeTokens([2], animated: false)
        let remaining = tokenElements(view)
        XCTAssertEqual(remaining.map { $0.accessibilityLabel }, ["Recipient 1", "Recipient 3"])
        XCTAssertTrue(remaining[0] === first[0])
        XCTAssertTrue(remaining[1] === first[2])
    }

    func testTokenFramesFollowTheirLayersAfterScrollingAndRelayout() throws {
        let view = tokens(12)
        view.scroll(to: .greatestFiniteMagnitude, animated: false)
        XCTAssertGreaterThan(view.bounds.minY, 0, "the tokens overflow the field")
        let layers = view.tokenLayers.filter { !$0.removing }
        let elements = tokenElements(view)
        XCTAssertEqual(elements.count, layers.count)
        for (element, layer) in zip(elements, layers) {
            XCTAssertEqual(element.accessibilityFrame, UIAccessibility.convertToScreenCoordinates(layer.frame, in: view))
        }
        let before = layers.map(\.frame)
        view.removeTokens([1], animated: false)
        XCTAssertNotEqual(layers[1].frame, before[1])
        for (element, layer) in zip(elements.dropFirst(), layers.dropFirst()) {
            XCTAssertEqual(element.accessibilityFrame, UIAccessibility.convertToScreenCoordinates(layer.frame, in: view))
        }
    }
}
#endif
