import Foundation
import XCTest
@testable import LoomCore

#if !canImport(AppKit)
final class TextBaselinePortableTests: XCTestCase {
    private let skin = LoomFont(name: "Skin", size: 13, ascender: 12, descender: -3, capHeight: 9)
    private let reference = LoomFont(name: "Reference", size: 13, ascender: 16, descender: -4, capHeight: 14)

    func testReferenceFontAlignsCapCentresWithNativeRounding() {
        XCTAssertEqual(LoomTextBaseline.lineHeight(skin), 15)
        XCTAssertEqual(LoomTextBaseline.capHeight(skin), 9)
        XCTAssertEqual(LoomTextBaseline.first(skin), 13)
        XCTAssertEqual(LoomTextBaseline.lift(skin, lineHeight: 15, spacing: 1), 0)
        XCTAssertEqual(LoomTextBaseline.lift(skin, lineHeight: 15, spacing: 1, matching: reference), -2)
        XCTAssertEqual(LoomTextBaseline.lift(skin, lineHeight: 15, spacing: 3, matching: reference), 0)

        let smallCap = LoomFont(name: "Other reference", size: 13, ascender: 16, descender: -4, capHeight: 8)
        XCTAssertEqual(LoomTextBaseline.lift(skin, lineHeight: 15, spacing: 1, matching: smallCap), 1)
        XCTAssertEqual(LoomTextBaseline.lift(skin, lineHeight: 15, spacing: 1, matching: reference), -2)
    }

    func testFontsThatKeepTheirPlacementAreNotLifted() {
        let fonts = [
            LoomFont(name: ".HostSystem", size: 13, ascender: 12, descender: -3, capHeight: 9),
            LoomFont(name: "Mono", size: 13, ascender: 12, descender: -3, capHeight: 9, isMonospaced: true),
            LoomFont(name: "No caps", size: 13, ascender: 12, descender: -3, capHeight: 0),
        ]
        for font in fonts {
            XCTAssertTrue(LoomTextBaseline.keepsSystemPlacement(font))
            XCTAssertEqual(LoomTextBaseline.lift(font, lineHeight: 15, spacing: 1, matching: reference), 0)
        }
    }
}
#endif
