import LoomCore
@testable import LoomUI
import XCTest

final class UIContextTests: XCTestCase {
    func testTheContextGivesDocumentsItsThemeTextAndTime() throws {
        var context = LoomUIContext(theme: .dark, localize: { "<" + $0 + ">" }, nativeControls: [], measureNativeControl: { _, width in CGSize(width: width, height: 20) })
        context.locale = Locale(identifier: "de_DE")
        context.timeZone = TimeZone(identifier: "Asia/Dubai")
        context.format = { key, args in "\(key)\(args.count)" }
        XCTAssertEqual(context.theme.identity, LoomTheme.dark.identity)
        let environment = try XCTUnwrap(context.makeEnvironment() as? ContextEnvironment)
        XCTAssertEqual(environment.localized("Chat.Title"), "<Chat.Title>")
        XCTAssertEqual(environment.formatted("Count", [.int(1), .int(2)]), "Count2")
        XCTAssertEqual(environment.loomLocale.identifier, "de_DE")
        XCTAssertEqual(environment.loomTimeZone.identifier, "Asia/Dubai")
        XCTAssertEqual(environment.loomTextFont(style: "body", weight: nil, size: 21), LoomTheme.dark.font(FontSpec(style: "body", size: 21)))
    }
}
