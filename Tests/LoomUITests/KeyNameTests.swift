import AppKit
import XCTest
@testable import LoomUI

final class KeyNameTests: XCTestCase {
    private func keyEvent(code: UInt16, characters: String) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                       characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }

    func testViewKeyNamesNameTheNavigationKeysAndNotTab() throws {
        let cases: [(UInt16, String, String?)] = [
            (123, "", "left"), (124, "", "right"), (125, "", "down"), (126, "", "up"),
            (53, "\u{1b}", "escape"), (116, "", "pageUp"), (121, "", "pageDown"), (115, "", "home"), (119, "", "end"),
            (36, "\r", "return"), (76, "\r", "return"), (51, "\u{7f}", "delete"), (117, "", "forwardDelete"), (49, " ", "space"),
            (48, "\t", nil), (0, "a", nil),
        ]
        for (code, characters, expected) in cases {
            XCTAssertEqual(LoomView.keyName(try keyEvent(code: code, characters: characters)), expected, "key code \(code)")
        }
    }

    func testPluginKeyNamesFallBackToTheCharactersForTheOtherNavigationKeys() throws {
        XCTAssertEqual(LoomPlugins.keyName(try keyEvent(code: 116, characters: "\u{F72C}")), "\u{F72C}")
        XCTAssertEqual(LoomPlugins.keyName(try keyEvent(code: 117, characters: "\u{F728}")), "\u{F728}")
    }
}
