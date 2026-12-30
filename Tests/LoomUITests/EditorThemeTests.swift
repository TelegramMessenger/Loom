import AppKit
import XCTest
import LoomUI
@testable import LoomCore
@testable import LoomTools

final class EditorThemeTests: XCTestCase {
    func testChromeThemeParity() {
        let light = EditorDesign.chromeTheme(dark: false)
        let dark = EditorDesign.chromeTheme(dark: true)
        XCTAssertFalse(light.isDark)
        XCTAssertTrue(dark.isDark)
        XCTAssertEqual(Set(light.colors.keys), Set(dark.colors.keys))
    }

    func testEditorDesignHexColorParsingFormattingAndSearchStyle() {
        let rgb = EditorDesign.parseHexColor("#2EA6FF")
        XCTAssertNotNil(rgb)
        XCTAssertEqual(EditorDesign.hexString(rgb!.cgColor), "#2EA6FF")

        let rgba = EditorDesign.parseHexColor("#2ea6ff80")
        XCTAssertNotNil(rgba)
        XCTAssertEqual(EditorDesign.hexString(rgba!.cgColor), "#2EA6FF (50%)")

        let nearOpaque = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.996)
        XCTAssertEqual(EditorDesign.hexString(nearOpaque.cgColor), "#FF0000")

        let gray = CGColor(gray: 0.5, alpha: 1)
        XCTAssertFalse(EditorDesign.hexString(gray).isEmpty)

        for invalid in ["", "2EA6FF", "#123", "#1234", "#12345", "#1234567", "#123456789", "#GGGGGG", "#12345Z"] {
            XCTAssertNil(EditorDesign.parseHexColor(invalid), invalid)
        }
    }
}
