#if os(iOS)
import LoomPlatform
import XCTest
@testable import LoomCore
@testable import LoomUI

final class AccessibilityPagingHookTests: XCTestCase {
    private static let screen = """
    ScrollView {
        VStack(spacing: 0) {
            Button("Top") {}.frame(width: 240, height: 40).id("top")
            Rect().frame(width: 240, height: 500)
            Button("Bottom") {}.frame(width: 240, height: 40).id("bottom")
        }
    }
    """

    private func flatten(_ items: [Any]?) -> [NSObject] {
        (items ?? []).compactMap { $0 as? NSObject }.flatMap { [$0] + flatten($0.accessibilityElements) }
    }

    private func element(_ host: LoomHost, id: String) throws -> LoomAccessibilityElement {
        let target = try XCTUnwrap(host.view.element(id: id), "no element \(id)")
        let all = flatten(host.view.accessibilityElements).compactMap { $0 as? LoomAccessibilityElement }
        return try XCTUnwrap(all.first { $0.element === target && !$0.scrollArea }, "no ax element \(id)")
    }

    func testOnAccessibilityFocusDefaultRevealsElement() throws {
        let host = try LoomHost(Self.screen, size: CGSize(width: 240, height: 150), trust: .app)
        let scroll = try XCTUnwrap(host.view.firstScroll())
        XCTAssertNil(host.view.accessibilityHooks)
        XCTAssertNil(host.view.onAccessibilityFocus)
        XCTAssertEqual(scroll.scrollOffset.y, 0)

        try element(host, id: "bottom").accessibilityElementDidBecomeFocused()
        XCTAssertGreaterThan(scroll.scrollOffset.y, 0)
    }

    func testOnAccessibilityFocusSuppressesOrFallsBackToReveal() throws {
        let host = try LoomHost(Self.screen, size: CGSize(width: 240, height: 150), trust: .app)
        let scroll = try XCTUnwrap(host.view.firstScroll())
        let bottom = try element(host, id: "bottom")

        var focused: [String] = []
        host.view.onAccessibilityFocus = { element in
            focused.append(element.style.id)
            return true
        }
        bottom.accessibilityElementDidBecomeFocused()
        XCTAssertEqual(focused, ["bottom"])
        XCTAssertEqual(scroll.scrollOffset.y, 0)

        host.view.onAccessibilityFocus = { element in
            focused.append(element.style.id)
            return false
        }
        bottom.accessibilityElementDidBecomeFocused()
        XCTAssertEqual(focused, ["bottom", "bottom"])
        XCTAssertGreaterThan(scroll.scrollOffset.y, 0)
    }

    func testAccessibilityScrollHandlerDefaultMatchesToday() throws {
        let host = try LoomHost(Self.screen, size: CGSize(width: 240, height: 150), trust: .app)
        let scroll = try XCTUnwrap(host.view.firstScroll())
        let area = try XCTUnwrap(host.view.accessibilityElements?.first as? LoomAccessibilityElement)
        XCTAssertNil(host.view.accessibilityHooks)
        XCTAssertNil(host.view.accessibilityScrollHandler)
        XCTAssertFalse(area.accessibilityScroll(.down))
        XCTAssertFalse(area.accessibilityScroll(.left))
        XCTAssertTrue(area.accessibilityScroll(.up))
        host.view.updateNow()
        XCTAssertGreaterThan(scroll.scrollOffset.y, 0)
    }

    func testAccessibilityScrollHandlerReceivesAllDirectionsAndOwnsResult() throws {
        let host = try LoomHost(Self.screen, size: CGSize(width: 240, height: 150), trust: .app)
        let scroll = try XCTUnwrap(host.view.firstScroll())
        let area = try XCTUnwrap(host.view.accessibilityElements?.first as? LoomAccessibilityElement)

        var received: [LoomAccessibilityScrollDirection] = []
        host.view.accessibilityScrollHandler = { target, direction in
            XCTAssertTrue(target === scroll)
            received.append(direction)
            return direction != .right
        }

        XCTAssertTrue(area.accessibilityScroll(.up))
        XCTAssertTrue(area.accessibilityScroll(.down))
        XCTAssertTrue(area.accessibilityScroll(.left))
        XCTAssertFalse(area.accessibilityScroll(.right))
        XCTAssertTrue(area.accessibilityScroll(.next))
        XCTAssertTrue(area.accessibilityScroll(.previous))

        XCTAssertEqual(received, [.up, .down, .left, .right, .next, .previous])
        XCTAssertEqual(scroll.scrollOffset.y, 0)
    }
}
#endif
